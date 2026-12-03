// Replays ios/Parity/riding-v1.json (tests/ParityExportRiding.java): riding mode's values and session over scripted
// streams, the stopped gate, RidingLink, and the layouts with their editor and saved forms. Every double here comes from
// + - * / and comparisons (RegenInference, the EMA, the efficiency's sums, the trace), in the Java's order, so each is
// compared bit for bit. The live range's readout goes through LiveRangeEstimator (exp), compared bit for bit too: it
// passes here; were Darwin's and the JDK's exp to differ in a last bit, the range fields are the ones that would show it.
import Foundation
import XCTest
@testable import VoltKit

final class RidingParityTests: XCTestCase {
    private static var golden: [String: Any]?
    private func json() throws -> [String: Any] {
        if let golden = Self.golden { return golden }
        let loaded = try Parity.load("riding-v1.json")
        Self.golden = loaded
        return loaded
    }

    /// A hex double or null.
    private func opt(_ value: Any?) -> Double? { value is NSNull ? nil : Parity.double(value) }
    private func same(_ a: Double?, _ b: Any?, _ what: String, _ failures: inout [String]) {
        let e = opt(b)
        let equal: Bool
        switch (a, e) {
        case (nil, nil): equal = true
        case let (x?, y?): equal = x.bitPattern == y.bitPattern || x.isNaN && y.isNaN
        default: equal = false
        }
        if !equal { failures.append("\(what): \(String(describing: a)) vs \(String(describing: e))") }
    }
    private func same<T: Equatable>(_ a: T, _ b: T, _ what: String, _ failures: inout [String]) {
        if a != b { failures.append("\(what): \(a) vs \(b)") }
    }
    private func long(_ v: Any?) -> Int64 { (v as! NSNumber).int64Value }

    // ---------------------------------------------------------------- values

    func testValuesAndSessionOverScriptedStreams() throws {
        let keys = RidingValues.KEYS.sorted()
        var steps = 0, checked = 0
        for script in try json()["values"] as! [[String: Any]] {
            let name = script["name"] as! String
            let open = long(script["open"])
            let session = RidingSession(profileId: "p-riding", scale: RidingValues.PowerScale(drawW: 1250, regenW: 500), nowMs: open)
            let whPerKm = Parity.double(script["whPerKm"])!
            if whPerKm > 0 { session.setPrior(LiveRangeEstimator.Prior.synthetic(whPerKm: whPerKm, fullWh: 700, lowestSeen: 10)) }
            var failures: [String] = []
            for (index, step) in (script["steps"] as! [[String: Any]]).enumerated() {
                let now = long(step["now"])
                for op in step["ops"] as! [[Any]] {
                    switch op[0] as! String {
                    case "recStart": session.values.setRecordingStart(op[1] is NSNull ? nil : long(op[1]))
                    case "recKm": session.setRecordingKm(opt(op[1]))
                    case "link": session.values.setLinkGeneration((op[1] as! NSNumber).intValue, connectionStartMs: long(op[2]))
                    case "reset": session.speedCollector().connectionReset()
                    case "nominal": session.values.setNominalIntervals(rideMs: long(op[1]), electricalMs: long(op[2]))
                    default: XCTFail("op \(op)")
                    }
                }
                var metrics: [Metric] = []
                for m in step["metrics"] as! [[Any]] {
                    let value = opt(m[1])
                    metrics.append(Metric(group: "Ride", key: m[0] as! String, label: m[0] as! String, value: value.map { String($0) },
                                          numericValue: value, sourceCmd: (m[2] as! NSNumber).intValue, updatedMs: long(m[3])))
                }
                for m in metrics where m.key == RidingValues.SPEED_KEY && m.numericValue != nil && m.updatedMs >= 0 {
                    session.speedCollector().accept(m.numericValue!, m.updatedMs)
                }
                session.feed(metrics, nowMs: now, charging: false, units: "km", tenths: true)
                checked += compare(session, now, keys, step["expect"] as! [String: Any], "\(name)[\(index)]", &failures)
                steps += 1
            }
            let resume = session.resume()
            let distance = (script["resumeDistance"] as! [Any]).map { Parity.double($0)! }
            let speed = (script["resumeSpeed"] as! [Any]).map { Parity.double($0)! }
            if resume.distance().map(\.bitPattern) != distance.map(\.bitPattern) { failures.append("\(name) resume distance") }
            if (resume.speed ?? []).map(\.bitPattern) != speed.map(\.bitPattern) { failures.append("\(name) resume speed") }
            XCTAssertEqual(Array(failures.prefix(20)), [], name)
        }
        XCTAssertGreaterThan(steps, 700)
        print("RidingParityTests: \(steps) steps, \(checked) values compared")
    }

    private func compare(_ session: RidingSession, _ now: Int64, _ keys: [String], _ e: [String: Any], _ at: String,
                         _ f: inout [String]) -> Int {
        let v = session.values
        var n = 0
        let readings = e["readings"] as! [Any]
        for (i, key) in keys.enumerated() {
            let r = v.reading(key, now)
            if let want = readings[i] as? [Any] {
                guard let r else { f.append("\(at) \(key) missing"); continue }
                same(r.value, want[0], "\(at) \(key).value", &f)
                same(r.updatedMs, long(want[1]), "\(at) \(key).updated", &f)
                same(r.intervalMs, long(want[2]), "\(at) \(key).interval", &f)
                same(r.ageMs, long(want[3]), "\(at) \(key).age", &f)
                same(r.sourceCmd, (want[4] as! NSNumber).intValue, "\(at) \(key).cmd", &f)
                same(r.stale, want[5] as! Bool, "\(at) \(key).stale", &f)
            } else if r != nil { f.append("\(at) \(key) present") }
            n += 1
        }
        let speed = v.speed(now), ws = e["speed"] as! [Any]
        same(speed.kmh, ws[0], "\(at) speed.kmh", &f); same(speed.lastKmh, ws[1], "\(at) speed.last", &f)
        same(speed.tenths, ws[2] as! Bool, "\(at) speed.tenths", &f); same(speed.stale, ws[3] as! Bool, "\(at) speed.stale", &f)
        let power = v.power(now), wp = e["power"] as! [Any]
        same(power.watts, wp[0], "\(at) power.watts", &f); same(power.countedWatts, wp[1], "\(at) power.counted", &f)
        same("\(power.direction)", wp[2] as! String, "\(at) power.direction", &f)
        same(power.peakDrawW, wp[3], "\(at) peakDraw", &f); same(power.peakRegenW, wp[4], "\(at) peakRegen", &f)
        same(power.peakInferredRegenW, wp[5], "\(at) peakInferredRegen", &f)
        let eff = v.efficiency(now), we = e["efficiency"] as! [Any]
        same(eff.whPerKm, we[0], "\(at) efficiency", &f); same(eff.coverage, we[1], "\(at) coverage", &f)
        same(eff.directionConfirmed, we[2] as! Bool, "\(at) eff.confirmed", &f)
        same(eff.directionKnownOrInferred, we[3] as! Bool, "\(at) eff.knownOrInferred", &f)
        same(v.batteryBand(now).map { "\($0)" } ?? "null", (e["band"] as? String) ?? "null", "\(at) band", &f)
        let energy = e["energy"] as! [Any]
        same(v.rideEnergyWh(), energy[0], "\(at) energy", &f); same(v.unconfirmedEnergyWh(), energy[1], "\(at) unconfirmed", &f)
        same(v.inferredDrawWh(), energy[2], "\(at) inferred", &f)
        same(v.inferredDrawThresholdW(), e["threshold"], "\(at) threshold", &f)
        same("\(v.direction())", e["direction"] as! String, "\(at) direction", &f)
        same("\(v.signState())", e["signState"] as! String, "\(at) signState", &f)
        let scale = e["scale"] as! [Any]
        same(v.scale.drawW, scale[0], "\(at) scale.draw", &f); same(v.scale.regenW, scale[1], "\(at) scale.regen", &f)
        same(v.takeScaleChanged(), scale[2] as! Bool, "\(at) scaleChanged", &f)
        let intervals = e["intervals"] as! [Any]
        same(v.intervalMs(RidingValues.SPEED_KEY), long(intervals[0]), "\(at) interval.speed", &f)
        same(v.intervalMs(RidingValues.POWER_KEY), long(intervals[1]), "\(at) interval.power", &f)
        same(v.intervalMs(RidingValues.BATTERY_KEY), long(intervals[2]), "\(at) interval.battery", &f)
        let trip = session.trip(), wt = e["trip"] as! [Any]
        same(trip.km, wt[0], "\(at) trip", &f); same(trip.fromRecording, wt[1] as! Bool, "\(at) trip.fromRecording", &f)
        same(session.maxKmh(), e["max"], "\(at) max", &f); same(session.averageKmh(), e["avg"], "\(at) avg", &f)
        same(session.rideTimeMs(now), long(e["rideTime"]), "\(at) rideTime", &f)
        same(v.recordingTimeMs(now) ?? -999, e["recTime"] is NSNull ? -999 : long(e["recTime"]), "\(at) recTime", &f)
        same(session.lastReadingMs(now), long(e["lastReading"]), "\(at) lastReading", &f)
        if let range = session.range() {
            let wr = e["range"] as! [Any]
            same(range.state.rawValue, wr[0] as! String, "\(at) range.state", &f); same(range.primary, wr[1], "\(at) range.primary", &f)
            same(range.decimals, (wr[2] as! NSNumber).intValue, "\(at) range.decimals", &f)
            same([range.approx, range.amber, range.held, range.stale, range.settling], [wr[3], wr[4], wr[5], wr[6], wr[7]].map { $0 as! Bool },
                 "\(at) range.flags", &f)
        } else { f.append("\(at) range missing") }
        let scooter = v.range(RidingLayout.RANGE_SCOOTER, now)!, wsr = e["scooterRange"] as! [Any]
        same(scooter.km, wsr[0], "\(at) scooterRange.km", &f); same(scooter.confidence, wsr[1], "\(at) scooterRange.confidence", &f)
        same(scooter.source, wsr[2] as! String, "\(at) scooterRange.source", &f)
        same(session.takeBandDrop(), e["bandDrop"] as! Bool, "\(at) bandDrop", &f)
        if let want = e["speedTrace"] as? [[Any]] { n += trace(v.speedTrace(now, 60_000), want, "\(at) speedTrace", &f) }
        if let want = e["powerTrace"] as? [[Any]] { n += trace(v.powerTrace(now, 60_000), want, "\(at) powerTrace", &f) }
        return n + 40
    }

    private func trace(_ points: [RidingValues.TracePoint], _ want: [[Any]], _ at: String, _ f: inout [String]) -> Int {
        if points.count != want.count { f.append("\(at) count \(points.count) vs \(want.count)"); return 0 }
        for (p, w) in zip(points, want) {
            same(p.t, long(w[0]), "\(at) t", &f); same(p.value, w[1], "\(at) value", &f)
            same([p.gapBefore, p.directionUnknown, p.directionUnconfirmed], [w[2], w[3], w[4]].map { $0 as! Bool }, "\(at) flags", &f)
        }
        return points.count
    }

    // ---------------------------------------------------------------- stopped gate, link

    func testStoppedGate() throws {
        var looks = 0
        for run in try json()["stopped"] as! [[[Any]]] {
            let gate = RidingStopped.Gate()
            for look in run {
                let shown = gate.update(nowMs: long(look[0]), connected: look[1] as! Bool, stationary: look[2] as! Bool, speedKmh: opt(look[3]))
                XCTAssertEqual(shown, look[4] as! Bool, "look \(looks)")
                XCTAssertEqual(gate.hideAtMs(), long(look[5]), "look \(looks)")
                looks += 1
            }
        }
        XCTAssertEqual(looks, 720)
    }

    func testRidingLinkEveryPath() throws {
        let cases = try json()["link"] as! [[String: Any]]
        for c in cases {
            var log = RidingLink.Log(process: 41)
            for o in c["before"] as! [[Bool]] { log.observe(connected: o[0], ownPause: o[1]) }
            let leave = RidingLink.Leave(log.now(), elapsedMs: 10_000)
            XCTAssertEqual(leave.state(), (c["leave"] as! [NSNumber]).map(\.int64Value))
            if c["otherProcess"] as! Bool { log = RidingLink.Log(process: 42) }
            for o in c["after"] as! [[Bool]] { log.observe(connected: o[0], ownPause: o[1]) }
            let now = log.now(), expect = c["expect"] as! [Bool]
            XCTAssertEqual(RidingLink.lost(linkSeen: c["linkSeen"] as! Bool, leave: leave, now: now, recording: c["recording"] as! Bool,
                                           elapsedMs: 10_000 + long(c["away"])), expect[0])
            XCTAssertEqual(now.connected, expect[1]); XCTAssertEqual(now.paused, expect[2])
        }
        XCTAssertEqual(cases.count, 720)
        for r in try json()["resume"] as! [[String: Any]] {
            let distance = (r["distance"] as? [Any])?.map { Parity.double($0)! }
            let leave = (r["leaveState"] as? [NSNumber])?.map(\.int64Value)
            let resume = RidingSession.Resume.of(r["profile"] as? String, long(r["opened"]), distance, speed: nil, autoEnds: -1, linkSeen: true, leave: leave)
            XCTAssertEqual(resume != nil, r["expect"] as! Bool, "\(r)")
        }
    }

    // ---------------------------------------------------------------- layouts

    func testCatalogFramesAndDefaults() throws {
        let j = try json()
        let catalog = j["catalog"] as! [[String: Any]]
        XCTAssertEqual(RidingLayout.CATALOG.map(\.id), catalog.map { $0["id"] as! String })
        for (c, w) in zip(RidingLayout.CATALOG, catalog) {
            XCTAssertEqual(RidingLayout.Kind.allCases.filter { c.accepts.contains($0) }.map(\.rawValue), w["accepts"] as! [String], c.id)
            XCTAssertEqual(RidingLayout.icon(c.id), w["icon"] as? String, c.id)
            XCTAssertEqual(RidingLayout.chipNamesItself(c.id), w["namesItself"] as! Bool)
            XCTAssertEqual(RidingLayout.chipHasUsualRoom(c.id), w["usualRoom"] as! Bool)
        }
        for (kind, ids) in j["choices"] as! [String: [String]] { XCTAssertEqual(RidingLayout.choices(RidingLayout.Kind(rawValue: kind)!), ids) }
        let frames = j["frames"] as! [[String: Any]]
        XCTAssertEqual(frames.map { $0["id"] as! String }, RidingLayout.FRAMES)
        for w in frames {
            let id = w["id"] as! String, f = RidingLayout.frameDef(id)!
            let spots = w["spots"] as! [[String: Any]]
            XCTAssertEqual(f.spots.map(\.id), spots.map { $0["id"] as! String })
            for (s, ws) in zip(f.spots, spots) {
                XCTAssertEqual(s.kind.rawValue, ws["kind"] as! String); XCTAssertEqual(s.fallback, ws["fallback"] as! String)
                XCTAssertEqual(RidingEditor.options(s), ws["options"] as! [String]); XCTAssertEqual(RidingEditor.number(id, s), ws["number"] as! Int)
            }
            let switches = w["switches"] as! [[Any]]
            XCTAssertEqual(f.switchIds, switches.map { $0[0] as! String })
            XCTAssertEqual(f.switchIds.map { f.switchDefaults[$0]! }, switches.map { $0[1] as! Bool })
            XCTAssertEqual(RidingEditor.switches(id), w["editorSwitches"] as! [String])
            XCTAssertEqual(RidingEditor.besideChips(id).map(\.id), w["besideChips"] as! [String])
        }
    }

    private func describe(_ layout: RidingLayout, _ w: [String: Any], _ what: String) {
        XCTAssertEqual(layout.toJson(), w["json"] as! String, "\(what) json")
        XCTAssertEqual(layout.frame, w["frame"] as! String, what)
        var contents: [String] = [], switches: [Bool] = []
        for id in RidingLayout.FRAMES {
            for s in RidingLayout.frameDef(id)!.spots { contents.append(layout.content(id, s.id)!) }
            for s in RidingEditor.SWITCHES { switches.append(layout.on(id, s)) }
        }
        XCTAssertEqual(contents, w["contents"] as! [String], what)
        XCTAssertEqual(switches, w["switches"] as! [Bool], what)
        XCTAssertEqual(RidingLayout.FRAMES.map { layout.isDefault($0) }, w["defaults"] as! [Bool], what)
    }

    func testParsingSavedForms() throws {
        let cases = try json()["parse"] as! [[String: Any]]
        for c in cases {
            let text = c["json"] as? String
            describe(RidingLayout.parse(text), c["expect"] as! [String: Any], text ?? "null")
            // What Android wrote reads back to itself: the saved form is stable both ways.
            let again = RidingLayout.parse(RidingLayout.parse(text).toJson())
            XCTAssertEqual(again.toJson(), (c["expect"] as! [String: Any])["json"] as! String)
        }
        XCTAssertEqual(cases.count, 20)
    }

    func testEditorScriptsAndSavedBytes() throws {
        var ops = 0
        for script in try json()["editor"] as! [[String: Any]] {
            let editor = RidingEditor(RidingLayout.parse(script["start"] as? String))
            for o in script["ops"] as! [[String: Any]] {
                let op = o["op"] as! [Any]
                let answer: Bool
                switch op[0] as! String {
                case "show": answer = editor.showFrame(op[1] as! String)
                case "choose": answer = editor.choose(op[1] as! String, op[2] as? String)
                case "set": answer = editor.set(op[1] as! String, op[2] as! Bool)
                default: editor.reset(); answer = true
                }
                let e = o["expect"] as! [String: Any]
                XCTAssertEqual(answer, e["answer"] as! Bool, "\(op)")
                XCTAssertEqual(editor.changed, e["changed"] as! Bool, "\(op)"); XCTAssertEqual(editor.canReset, e["canReset"] as! Bool, "\(op)")
                XCTAssertEqual(editor.spots(editor.frame).map(\.id), e["spots"] as! [String], "\(op)")
                describe(editor.working, e, "\(op)")
                ops += 1
            }
        }
        XCTAssertEqual(ops, 32)
    }

    func testPowerScaleSavedForm() throws {
        let j = try json()
        for s in j["scaleSave"] as! [[Any]] {
            let scale = RidingValues.PowerScale(drawW: Parity.double(s[0])!, regenW: Parity.double(s[1])!)
            XCTAssertEqual(RidingConfig.scaleJson(scale), s[2] as! String)
        }
        for s in j["scaleRead"] as! [[Any]] {
            let storage = MemoryPrefStorage()
            if let text = s[0] as? String { storage.set(.string(text), "app_settings", "riding_power_scale_v1_p1") }
            let scale = RidingConfig(storage, profileId: "p1").powerScale()
            XCTAssertEqual(scale.drawW.bitPattern, Parity.double(s[1])!.bitPattern, "\(s[0])")
            XCTAssertEqual(scale.regenW.bitPattern, Parity.double(s[2])!.bitPattern, "\(s[0])")
        }
        // The layout under Android's key, as Android's bytes.
        let storage = MemoryPrefStorage()
        let config = RidingConfig(storage, profileId: "p1")
        let layout = RidingLayout(); layout.setFrame(RidingLayout.HALO); layout.setContent(RidingLayout.HALO, "tile_1", RidingLayout.GPS_ACCURACY)
        config.save(layout)
        guard case let .string(text)? = storage.value("app_settings", "riding_layout_v1_p1", as: .string) else { return XCTFail("not saved") }
        XCTAssertEqual(text, "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"tile_1\":\"gps_accuracy\"}}}}")
        XCTAssertEqual(config.layout().toJson(), text, "a content the iPhone can't show yet stays in the saved form")
    }
}
