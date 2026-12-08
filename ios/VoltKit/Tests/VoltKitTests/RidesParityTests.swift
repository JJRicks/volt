// Replays the range and rides golden cases (ios/Parity/rides-v1.json, written from Volt's Java by
// tests/ParityExportRides.java) against VoltKit's ports.
//
// Precision: integers, enums, flags and every displayed string match exactly, and so do doubles from + - * / alone (the
// ride summaries, the learned range, the totals). The live range (LiveRangeEstimator, RangeReadout) passes through exp(),
// which may differ in the last bit between the JDK and Darwin's libm, so its doubles are compared within 1e-9 relative.
import Foundation
import XCTest
@testable import VoltKit

enum R {
    static var cached: [String: Any]?
    static func json() throws -> [String: Any] {
        if let cached { return cached }
        let loaded = try Parity.load("rides-v1.json")
        cached = loaded
        return loaded
    }
    static func double(_ value: Any?) -> Double? { value is NSNull ? nil : Parity.double(value) }
    static func string(_ value: Any?) -> String? { value as? String }
    static func int(_ value: Any?) -> Int64? { (value as? NSNumber).map { $0.int64Value } }
    static func bool(_ value: Any?) -> Bool? { value as? Bool }
    static func liveBool(_ value: Any?) -> Bool? { (value as! String) == "null" ? nil : (value as! String) == "true" }

    /// Bit-for-bit, any NaN equal to any NaN.
    static func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return x.isNaN && y.isNaN || x.bitPattern == y.bitPattern
        default: return false
        }
    }
    /// Within 1e-9 relative (values that went through exp()); a non-finite value must be the same value.
    static func close(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return same(x, y) || x.isFinite && y.isFinite && abs(x - y) <= 1e-9 * max(abs(x), abs(y))
        default: return false
        }
    }

    static func formatted(_ value: RideFormatted?, _ expect: Any?) -> Bool {
        guard let expect = expect as? [String: Any] else { return value == nil }
        guard let value else { return false }
        return value.text == expect["text"] as! String && value.numberRanges == (expect["numbers"] as! [Int])
            && value.unitRanges == (expect["units"] as! [Int])
    }

    /// The journal rows as RideStore.Row.
    static func rows(_ ride: [String: Any]) -> [RideStore.Row] {
        let keys = ride["keys"] as! [String]
        return (ride["rows"] as! [[Any]]).map { row in
            let kind = row[0] as! String
            func long(_ i: Int) -> Int64 { (row[i] as! NSNumber).int64Value }
            switch kind {
            case "START": return .start(wallMs: long(1), monoMs: long(2), scooterId: row[3] as! String, label: row[4] as! String, direction: row[5] as! String)
            case "S":
                let mono = long(2)
                var values: [String: RideStore.Sample] = [:]
                for sensor in row[3] as! [[Any]] {
                    let key = keys[(sensor[0] as! NSNumber).intValue]
                    let number = (sensor[1] as? String).map { Double($0)! }
                    let cmd = sensor.count > 2 ? (sensor[2] as! NSNumber).intValue : -1
                    let updated = sensor.count > 2 ? (sensor[3] as! NSNumber).int64Value : mono
                    values[key] = RideStore.Sample(number: number, sourceCmd: cmd, updatedMonoMs: updated)
                }
                return .sample(wallMs: long(1), monoMs: mono, values: values)
            case "GAP": return .gap(wallMs: long(1), monoMs: long(2), switchedOff: row.count > 3 && row[3] as! Bool)
            case "HEARTBEAT": return .heartbeat(wallMs: long(1), monoMs: long(2))
            case "STOP": return .stop(wallMs: long(1), monoMs: long(2), details: row[3] as! String)
            case "RECOVER": return .recover
            case "DIRECTION": return .direction(row[1] as! String)
            case "NOTE": return .note(row[1] as! String)
            case "RENAME": return .rename(row[1] as! String)
            case "CHARGE": return .charge(row[1] as! String)
            default: fatalError("unknown row \(kind)")
            }
        }
    }

    /// Every ride's evidence, replayed from its rows; ride i is "ride-i".
    static func evidence() throws -> [LearnedRangeEstimate.Evidence] {
        try (json()["rides"] as! [[String: Any]]).enumerated().map { index, ride in
            LearnedRangeEstimate.inspect(rows: rows(ride), id: "ride-\(index)")!
        }
    }

    static func learned(_ c: [String: Any], _ evidence: [LearnedRangeEstimate.Evidence]) -> LearnedRangeEstimate.Result {
        let set = (c["rides"] as! [Int]).map { $0 < 0 ? LearnedRangeEstimate.inspect(nil, nil) : evidence[$0] }
        return LearnedRangeEstimate.calculate(profile: c["profile"] as? String, evidence: set, now: int(c["now"])!,
                                              unreadable: Int(int(c["unreadable"]) ?? 0))
    }
}

final class RidesParityTests: XCTestCase {
    func testPowerSignMatchesJava() throws {
        var checked = 0
        for sequence in try R.json()["powerSign"] as! [[String: Any]] {
            var sign = PowerSign()
            for step in sequence["steps"] as! [[String: Any]] {
                let value = R.double(step["value"])!
                if step["op"] as! String == "signState" { sign.signState(value) } else { sign.current(value) }
                let e = step["expect"] as! [String: Any]
                XCTAssertEqual(sign.state, Int(R.int(e["state"])!))
                XCTAssertEqual(sign.signedNow, R.bool(e["signedNow"]))
                XCTAssertEqual(sign.signedRide, R.bool(e["signedRide"]))
                XCTAssertEqual(sign.present, R.bool(e["present"]))
                XCTAssertEqual(sign.everKnown, R.bool(e["everKnown"]))
                XCTAssertEqual(sign.latestUnknown, R.bool(e["latestUnknown"]))
                XCTAssertEqual(sign.sawNegative, R.bool(e["sawNegative"]))
                XCTAssertEqual(PowerSign(state: sign.state), sign)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 200)
    }

    func testRangeFollowAndSourceMatchJava() throws {
        let json = try R.json()
        let follow = json["rangeFollow"] as! [String: Any]
        for c in follow["targets"] as! [[String: Any]] {
            XCTAssertEqual(RangeFollowPolicy.target(pid: Int(R.int(c["pid"])!), ridingMode: R.double(c["mode"]), offered: c["offered"] as? [Int]),
                           R.int(c["expect"]).map(Int.init), "\(c)")
        }
        for sequence in follow["sequences"] as! [[String: Any]] {
            let policy = RangeFollowPolicy()
            for step in sequence["steps"] as! [[String: Any]] {
                switch step["op"] as! String {
                case "reset": policy.reset()
                case "forgetSimulation": policy.forgetSimulation()
                default:
                    let next = policy.next(profile: step["profile"] as? String, pid: Int(R.int(step["pid"])!), mode: R.double(step["mode"]),
                                           offered: step["offered"] as? [Int], current: R.int(step["current"]).map(Int.init),
                                           connected: step["connected"] as! Bool, ready: step["ready"] as! Bool, busy: step["busy"] as! Bool,
                                           fresh: step["fresh"] as! Bool, enabled: step["enabled"] as! Bool)
                    XCTAssertEqual(next, R.int(step["expect"]).map(Int.init), "\(step)")
                }
            }
        }
        for c in json["rangeSource"] as! [[String: Any]] {
            switch c["kind"] as! String {
            case "learned": XCTAssertEqual(RangeSource.learned(profileId: c["profile"] as? String, stored: c["stored"] as? String), c["expect"] as? Bool)
            case "learnedKm":
                let km = RangeSource.learnedKm(learned: c["learned"] as! Bool, simulating: c["simulating"] as! Bool,
                                               batteryPercent: R.double(c["battery"]), learnedKm: R.double(c["km"]))
                XCTAssertTrue(R.same(km, R.double(c["expect"])), "\(c)")
            default: XCTAssertEqual(RangeSource.key(c["profile"] as! String), c["expect"] as? String)
            }
        }
    }

    func testDisplayTextMatchesJava() throws {
        var checked = 0
        for c in try R.json()["text"] as! [[String: Any]] {
            let value = R.double(c["value"])!, units = c["units"] as! String, decimals = Int(R.int(c["decimals"]) ?? 0)
            let actual: RideFormatted
            switch c["kind"] as! String {
            case "rangeFigure": actual = RangeFigure.of(value, units: units)
            case "rangeFigurePrimary": actual = RangeFigure.primary(value, units: units)
            case "distance": actual = RideText.distance(value, units: units, decimals: decimals)
            case "speed": actual = RideText.speed(value, units: units)
            case "quantityWh": actual = RideText.quantity(value, unit: "Wh", decimals: decimals)
            case "efficiency": actual = RideText.efficiency(perKm: value, perMile: R.double(c["perMile"])!, net: c["net"] as! Bool, units: units)
            default: XCTFail("unknown kind"); continue
            }
            XCTAssertTrue(R.formatted(actual, c["expect"]), "\(c) gave \(actual)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testRideSummariesMatchJava() throws {
        let rides = try R.json()["rides"] as! [[String: Any]]
        let evidence = try R.evidence()
        for (index, ride) in rides.enumerated() {
            let name = ride["name"] as! String
            let s = RideStore.summary(R.rows(ride), id: "ride-\(index)")!
            let expect = ride["expect"] as! [String: Any]
            let doubles: [String: Double?] = [
                "startBatteryPercent": s.startBatteryPercent, "endBatteryPercent": s.endBatteryPercent, "batteryDropPercent": s.batteryDropPercent,
                "startVoltageV": s.startVoltageV, "minimumVoltageV": s.minimumVoltageV, "maximumVoltageV": s.maximumVoltageV,
                "observedVoltageDropV": s.observedVoltageDropV, "minimumTemperatureC": s.minimumTemperatureC,
                "maximumTemperatureC": s.maximumTemperatureC, "startOdometerKm": s.startOdometerKm, "endOdometerKm": s.endOdometerKm,
                "distanceKm": s.distanceKm, "distanceMiles": s.distanceMiles, "speedIntegratedDistanceKm": s.speedIntegratedDistanceKm,
                "averageSpeedKmh": s.averageSpeedKmh, "movingAverageSpeedKmh": s.movingAverageSpeedKmh, "maximumSpeedKmh": s.maximumSpeedKmh,
                "averageAbsolutePowerW": s.averageAbsolutePowerW, "peakAbsolutePowerW": s.peakAbsolutePowerW,
                "maximumAbsoluteCurrentA": s.maximumAbsoluteCurrentA, "measuredThroughputWh": s.measuredThroughputWh, "drawWh": s.drawWh,
                "regeneratedWh": s.regeneratedWh, "netConsumptionWh": s.netConsumptionWh, "returnedWh": s.returnedWh,
                "throughputWhPerKm": s.throughputWhPerKm, "throughputWhPerMile": s.throughputWhPerMile, "netWhPerKm": s.netWhPerKm,
                "netWhPerMile": s.netWhPerMile, "electricalCoverage": s.electricalCoverage, "speedCoverage": s.speedCoverage,
                "movingThroughputWh": s.movingThroughputWh, "stationaryThroughputWh": s.stationaryThroughputWh,
                "unknownMotionThroughputWh": s.unknownMotionThroughputWh, "unsignedDrawWh": s.unsignedDrawWh,
                "averageSpeedShownKmh": RideAverages.speedKmh(s),
            ]
            let longs: [String: Int64] = [
                "schemaVersion": 1, "startWallMs": s.startWallMs, "endWallMs": s.endWallMs, "elapsedMs": s.elapsedMs, "sampleCount": s.sampleCount,
                "gapCount": s.gapCount, "directionChanges": s.directionChanges, "clockDiscontinuities": s.clockDiscontinuities,
                "electricalCoverageMs": s.electricalCoverageMs, "skippedElectricalMs": s.skippedElectricalMs, "speedCoverageMs": s.speedCoverageMs,
                "movingMs": s.movingMs, "stationaryMs": s.stationaryMs, "confirmedDirectionCoverageMs": s.confirmedDirectionCoverageMs,
                "unconfirmedDirectionCoverageMs": s.unconfirmedDirectionCoverageMs, "movingElectricalCoverageMs": s.movingElectricalCoverageMs,
                "stationaryElectricalCoverageMs": s.stationaryElectricalCoverageMs,
                "unknownMotionElectricalCoverageMs": s.unknownMotionElectricalCoverageMs, "shownEndWallMs": s.shownEndWallMs,
                "shownElapsedMs": s.shownElapsedMs, "startMonotonicMs": s.startMonotonicMs, "shownGapCount": s.shownGapCount,
                "stopLastReadingMonotonicMs": s.stopLastReadingMonotonicMs, "stopDisconnectCode": Int64(s.stopDisconnectCode),
            ]
            let flags: [String: Bool] = [
                "directionConfirmed": s.directionConfirmed, "active": s.active, "recovered": s.recovered, "odometerReset": s.odometerReset,
                "automaticStop": s.automaticStop, "noMotionStop": s.noMotionStop, "chargingStop": s.chargingStop, "stopSwitchedOff": s.stopSwitchedOff,
                "stopEndsAtMotion": s.stopEndsAtMotion, "stopPhoneBluetoothOff": s.stopPhoneBluetoothOff, "endedByItself": s.endedByItself,
            ]
            let strings: [String: String?] = [
                "scooterId": s.scooterId, "label": s.label, "notes": s.notes, "currentDirection": s.currentDirection,
                "energyInterpretation": s.energyInterpretation, "efficiencyStatus": s.efficiencyStatus, "stopReason": s.stopReasonName,
                "rawStopReason": s.stopReason,
            ]
            var seen = 0
            for (key, value) in expect where key != "shown" {
                if let mine = doubles[key] { XCTAssertTrue(R.same(mine, R.double(value)), "\(name): \(key) \(String(describing: mine)) vs \(String(describing: R.double(value)))") }
                else if let mine = longs[key] { XCTAssertEqual(mine, R.int(value), "\(name): \(key)") }
                else if let mine = flags[key] { XCTAssertEqual(mine, R.bool(value), "\(name): \(key)") }
                else if let mine = strings[key] { XCTAssertEqual(mine, R.string(value), "\(name): \(key)") }
                else { XCTFail("\(name): no Swift field for \(key)"); continue }
                seen += 1
            }
            XCTAssertEqual(seen, expect.count - 1)
            // What the ride's page shows.
            let shown = expect["shown"] as! [String: Any]
            for units in ["mi", "km", "dual"] {
                let e = shown[units] as! [String: Any]
                XCTAssertTrue(R.formatted(s.distanceKm.map { RideText.distance($0, units: units) }, e["distance"]), "\(name) \(units) distance")
                XCTAssertTrue(R.formatted(RideAverages.speedKmh(s).map { RideText.speed($0, units: units) }, e["averageSpeed"]), "\(name) \(units) speed")
                let km = s.netWhPerKm ?? s.throughputWhPerKm, mi = s.netWhPerMile ?? s.throughputWhPerMile
                let efficiency = km != nil && mi != nil ? RideText.efficiency(perKm: km!, perMile: mi!, net: s.netWhPerKm != nil, units: units) : nil
                XCTAssertTrue(R.formatted(efficiency, e["efficiency"]), "\(name) \(units) efficiency")
            }
            XCTAssertTrue(R.formatted(s.drawWh.map { RideText.quantity($0, unit: "Wh", decimals: 2) }, shown["draw"]), "\(name) draw")
            XCTAssertTrue(R.formatted(s.returnedWh.map { RideText.quantity($0, unit: "Wh", decimals: 2) }, shown["input"]), "\(name) input")
            XCTAssertTrue(R.formatted(s.netConsumptionWh.map { RideText.quantity($0, unit: "Wh", decimals: 2) }, shown["net"]), "\(name) net")
            XCTAssertEqual(s.confirmedDirectionCoverageMs > 0 && !s.directionConfirmed, shown["partialDirection"] as? Bool)
            // Learned range's evidence from the same replay.
            let e = ride["evidence"] as! [String: Any], mine = evidence[index]
            XCTAssertEqual(mine.rejection, R.string(e["rejection"]), name)
            XCTAssertTrue(R.same(mine.rideWh, R.double(e["rideWh"])), "\(name) rideWh")
            XCTAssertEqual(mine.bandPoints, (e["bandPoints"] as! [Int]), name)
            XCTAssertTrue(zip(mine.bandWh, (e["bandWh"] as! [Any]).map { R.double($0) }).allSatisfy { R.same($0, $1) }, "\(name) bandWh")
        }
    }

    func testKeepRuleMatchesJava() throws {
        var discarded = 0
        for c in try R.json()["keepRule"] as! [[String: Any]] {
            let name = c["name"] as! String
            let a = RideStore.replay(R.rows(c), id: "short")!
            XCTAssertTrue(a.stopped, name)
            var asked = false
            let phone: (() -> Double?)?
            if c["phone"] as? String == "none" { phone = nil }
            else { let km = R.double(c["phone"]); phone = { asked = true; return km } }
            let tooShort = RideStore.tooShort(a, phoneKm: phone)
            let e = c["expect"] as! [String: Any]
            XCTAssertEqual(tooShort, e["tooShort"] as? Bool, name)
            XCTAssertEqual(asked, e["phoneAsked"] as? Bool, name)
            if tooShort { discarded += 1 }
        }
        XCTAssertGreaterThan(discarded, 5)
    }

    /// The scooter's chart series. Exact, except ChartScale (log10 and pow) within 1e-9 relative.
    func testRideChartDataMatchesJava() throws {
        let json = try R.json()
        let rides = json["rides"] as! [[String: Any]]
        var lines = 0
        for c in json["charts"] as! [[String: Any]] {
            let index = Int(R.int(c["ride"])!), full = c["full"] as! Bool, miles = c["miles"] as! Bool
            let a = RideStore.replay(R.rows(rides[index]), id: "ride-\(index)", keepAllPoints: full)!
            let points = full ? a.points : RideChartData.trendPoints(a)
            XCTAssertEqual(Int64(points.count), R.int(c["points"]), "ride \(index) points")
            var series = RideChartData.build(points, miles: miles)
            let distance = RideChartData.odometerDistance(points, miles: miles, ride: RideStore.Summary(a))
            var expected = c["series"] as! [[String: Any]]
            // The GPS distance line needs PhoneRideStore: the odometer's is compared, the GPS one left out.
            if let distance { series.append(distance) } else {
                XCTAssertEqual(expected[expected.count - 2]["label"] as? String, "gps_distance")
                expected.remove(at: expected.count - 2)
            }
            // The Battery temperature line (#969), after distance in the export: °F with miles, °C without.
            series.append(RideChartData.temperature(points, temperatureUnit: miles ? "f" : nil))
            XCTAssertEqual(series.count, expected.count, "ride \(index) lines")
            for (line, e) in zip(series, expected) {
                let at = "ride \(index) full \(full) miles \(miles) \(line.key)"
                XCTAssertEqual(line.key, e["key"] as? String, at)
                XCTAssertEqual(line.unit, e["unit"] as? String, at)
                let custom = line.key == RideChartData.distanceKey || line.key == RideChartData.temperatureKey
                XCTAssertTrue(custom ? R.close(line.min, R.double(e["min"])) : R.same(line.min, R.double(e["min"])), "\(at) min")
                XCTAssertTrue(custom ? R.close(line.max, R.double(e["max"])) : R.same(line.max, R.double(e["max"])), "\(at) max")
                XCTAssertEqual(line.endTime, R.int(e["endTime"]), at)
                XCTAssertEqual(line.typicalIntervalMs, R.int(e["typicalIntervalMs"]), at)
                XCTAssertEqual(line.available, e["available"] as? Bool, at)
                XCTAssertEqual(line.clipsAbove, e["clipsAbove"] as? Bool, at)
                let values = e["values"] as! [[Any]]
                XCTAssertEqual(line.values.count, values.count, at)
                for (v, ev) in zip(line.values, values) {
                    XCTAssertEqual(v.time, R.int(ev[0]), at)
                    XCTAssertTrue(R.same(v.value, R.double(ev[1])), "\(at) value at \(v.time)")
                    XCTAssertEqual(Int64(v.segment), R.int(ev[2]), at)
                }
                for d in e["draw"] as! [[String: Any]] {
                    XCTAssertEqual(line.drawIndices(R.double(d["from"])!, R.double(d["to"])!, columns: Int(R.int(d["columns"])!)), d["expect"] as! [Int], at)
                }
                for sample in e["samples"] as! [[String: Any]] {
                    let found = line.sampleAt(R.double(sample["time"])!)
                    let index = found.flatMap { f in line.values.firstIndex(of: f) }
                    XCTAssertEqual(index.map(Int64.init), R.int(sample["expect"]), "\(at) sample at \(R.double(sample["time"])!)")
                }
                if let spans = e["lowSpeedSpans"] as? [Any] {
                    XCTAssertEqual(RideChartData.lowSpeedSpans(line), spans.map { R.double($0)! }, at)
                }
                lines += 1
            }
            XCTAssertEqual(series.count, expected.count - (distance == nil ? 1 : 0))
        }
        XCTAssertGreaterThan(lines, 100)
        for c in json["chartScale"] as! [[String: Any]] {
            let r = ChartScale.range(metric: c["metric"] as? String, unit: c["unit"] as? String, absolute: c["absolute"] as! Bool,
                                     low: R.double(c["low"])!, high: R.double(c["high"])!)
            let e = c["expect"] as! [Any]
            XCTAssertTrue(R.close(r.min, R.double(e[0])) && R.close(r.max, R.double(e[1])), "\(c) gave \(r)")
        }
    }

    /// F01: a ride with no summary is rejected evidence, never a crash, and calculate skips it (as Java does).
    func testEvidenceWithoutSummary() throws {
        let e = try R.json()["noSummaryEvidence"] as! [String: Any]
        let none = LearnedRangeEstimate.inspect(nil, nil)
        XCTAssertNil(none.summary)
        XCTAssertEqual(none.rejection, e["rejection"] as? String)
        XCTAssertEqual(none.rideWh != nil, e["rideWh"] as? Bool)
        XCTAssertEqual(Int64(none.gaugePoints), R.int(e["gaugePoints"]))
        let r = LearnedRangeEstimate.calculate(profile: "A", evidence: [none, none], now: 1800000000000)
        XCTAssertEqual(r.rides, 0)
        XCTAssertEqual(r.rejectedRides, 0)
    }

    /// F02: the switch-off verdict's gap, marked live or carried by the replay row, never breaks coverage.
    func testLiveSwitchOffMarkMatchesReplay() throws {
        let c = try (R.json()["keepRule"] as! [[String: Any]]).first { ($0["name"] as! String).hasPrefix("a 4 s jostle, then switched off (the verdict") }!
        let rows = R.rows(c)
        guard case let .start(wall, mono, scooter, label, direction) = rows[0] else { return XCTFail("no START") }
        let live = RideStore.Accumulator(id: "live", scooterId: scooter, label: label, wallMs: wall, monoMs: mono,
                                         direction: RideStore.CurrentDirection(journal: direction))
        for row in rows.dropFirst() {
            if case let .gap(w, m, switchedOff) = row {
                live.apply(.gap(wallMs: w, monoMs: m))
                if switchedOff { live.markGapSwitchedOff() }
            } else { live.apply(row) }
        }
        XCTAssertTrue(RideStore.tooShort(live, phoneKm: { 0.45 }))
        XCTAssertTrue(RideStore.tooShort(RideStore.replay(rows, id: "replay")!, phoneKm: { 0.45 }))
    }

    func testStopDetailsRoundTrip() {
        XCTAssertEqual(RideStore.stopDetails(reason: RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: true), lastReadingMono: 1234),
                       "AUTO_QUIET_DISCONNECT;last=1234;code=8;phone_bt=off")
        XCTAssertEqual(RideStore.stopDetails(reason: RideStore.switchedOffStopReason(), lastReadingMono: -1), "AUTO_QUIET_DISCONNECT;last=-1;code=-2")
        XCTAssertEqual(RideStore.stopDetails(reason: "AUTO_QUIET_DISCONNECT;code=99999999999", lastReadingMono: 5), "AUTO_QUIET_DISCONNECT;last=5;code=-1")
        XCTAssertEqual(RideStore.stopDetails(reason: RideStore.stopAutoParked, lastReadingMono: 5), RideStore.stopAutoParked)
        XCTAssertEqual(RideStore.stopDetails(reason: "anything else", lastReadingMono: 5), "")
    }

    func testLearnedRangeMatchesJava() throws {
        let evidence = try R.evidence()
        var checked = 0
        for c in try R.json()["learned"] as! [[String: Any]] {
            let r = R.learned(c, evidence), e = c["expect"] as! [String: Any], label = "\(c["rides"]!) at \(c["now"]!)"
            XCTAssertEqual(r.status.rawValue, e["status"] as? String, label)
            XCTAssertEqual(r.model.rawValue, e["model"] as? String, label)
            XCTAssertEqual(r.reason, R.string(e["reason"]), label)
            for (mine, key) in [(r.rides, "rides"), (r.rejectedRides, "rejectedRides"), (r.unreadableRides, "unreadableRides"),
                                (r.energyRides, "energyRides"), (r.gaugePoints, "gaugePoints")] {
                XCTAssertEqual(Int64(mine), R.int(e[key]), "\(label) \(key)")
            }
            for (mine, key) in [(r.distanceKm, "distanceKm"), (r.batteryPoints, "batteryPoints"), (r.energyKm, "energyKm"), (r.fullRangeKm, "fullRangeKm"),
                                (r.minimumTemperatureC, "minimumTemperatureC"), (r.maximumTemperatureC, "maximumTemperatureC"),
                                (r.minimumBatteryPercent, "minimumBatteryPercent"), (r.maximumBatteryPercent, "maximumBatteryPercent"),
                                (r.whPerKm, "whPerKm"), (r.likelyLowFactor, "likelyLowFactor"), (r.likelyHighFactor, "likelyHighFactor")] as [(Double?, String)] {
                XCTAssertTrue(R.same(mine, R.double(e[key])), "\(label) \(key): \(String(describing: mine)) vs \(String(describing: R.double(e[key])))")
            }
            XCTAssertEqual(r.lowestSeenPercent.map(Int64.init), R.int(e["lowestSeenPercent"]), label)
            for at in e["at"] as! [[String: Any]] {
                let percent = R.double(at["percent"])
                XCTAssertTrue(R.same(r.remainingKm(percent), R.double(at["remainingKm"])), "\(label) remainingKm at \(String(describing: percent))")
                XCTAssertTrue(R.same(r.likelyLowKm(percent), R.double(at["likelyLowKm"])), label)
                XCTAssertTrue(R.same(r.likelyHighKm(percent), R.double(at["likelyHighKm"])), label)
                XCTAssertTrue(R.same(percent.flatMap { r.energyLeftWh($0) }, R.double(at["energyLeftWh"])), label)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 300)
    }

    /// Doubles within 1e-9 relative: the estimator and the readout's filter go through exp().
    func testLiveRangeMatchesJava() throws {
        let json = try R.json()
        let evidence = try R.evidence(), learned = json["learned"] as! [[String: Any]]
        var checked = 0
        for c in json["liveRange"] as! [[String: Any]] {
            let name = c["name"] as! String, p = c["prior"] as! [String: Any]
            let prior: LiveRangeEstimator.Prior?
            if p["kind"] as! String == "learned" {
                prior = .of(R.learned(learned[Int(R.int(p["learned"])!)], evidence))
            } else {
                prior = .synthetic(whPerKm: R.double(p["whPerKm"])!, fullWh: R.double(p["fullWh"])!, lowestSeen: R.int(p["lowestSeen"]).map(Int.init))
            }
            let estimator = LiveRangeEstimator(), readout = RangeReadout()
            estimator.reset(prior)
            for (i, step) in (c["steps"] as! [[String: Any]]).enumerated() {
                if let a = step["accept"] as? [Any] {
                    estimator.accept(monoMs: R.int(a[0])!, speedKmh: R.double(a[1]), powerW: R.double(a[2]), socPercent: R.double(a[3]),
                                     odometerKm: R.double(a[4]), charging: a[5] as! Bool)
                }
                let s = estimator.snapshot(R.int(step["at"])!)
                let v = readout.update(s, units: step["units"] as! String, tenths: step["tenths"] as! Bool)
                let e = step["expect"] as! [[Any]], es = e[0], ev = e[1], at = "\(name) step \(i)"
                XCTAssertEqual([s.available, s.charging, s.energyModel], [es[0] as! Bool, es[1] as! Bool, es[2] as! Bool], at)
                for (k, mine) in [s.rawKm, s.energyLeftWh, s.rateWhPerKm, s.cruiseKmh, s.batteryPercent, s.liveShare, s.movingKm].enumerated() {
                    XCTAssertTrue(R.close(mine, R.double(es[3 + k])), "\(at) snapshot \(k): \(String(describing: mine)) vs \(String(describing: R.double(es[3 + k])))")
                }
                XCTAssertEqual(s.atPaceMs, R.int(es[10]), at)
                XCTAssertEqual([s.held, s.settling, s.belowSeen, s.stale], [es[11] as! Bool, es[12] as! Bool, es[13] as! Bool, es[14] as! Bool], at)
                XCTAssertEqual(v.state.rawValue, ev[0] as? String, at)
                XCTAssertTrue(R.close(v.primary, R.double(ev[1])), "\(at) primary \(String(describing: v.primary)) vs \(String(describing: R.double(ev[1])))")
                XCTAssertTrue(R.close(v.secondaryKm, R.double(ev[2])), "\(at) secondary")
                XCTAssertEqual(v.primaryIsKm, ev[3] as? Bool, at)
                XCTAssertEqual(Int64(v.decimals), R.int(ev[4]), at)
                XCTAssertEqual([v.approx, v.amber, v.held, v.stale, v.settling], [ev[5] as! Bool, ev[6] as! Bool, ev[7] as! Bool, ev[8] as! Bool, ev[9] as! Bool], at)
                checked += 1
                if checked > 0 && testRun?.failureCount ?? 0 > 20 { return }
            }
        }
        XCTAssertGreaterThan(checked, 2000)
    }

    func testRideAutoStopPolicyMatchesJava() throws {
        let section = try R.json()["autoStop"] as! [String: Any]
        for c in section["loss"] as! [[String: Any]] {
            XCTAssertEqual(RideAutoStopPolicy.loss(permissions: c["permissions"] as! Bool, bluetoothEnabled: c["enabled"] as! Bool,
                                                   recoverable: c["recoverable"] as! Bool, adapterOffLast: c["adapterOffLast"] as! Bool).rawValue,
                           c["expect"] as? String)
        }
        func link(_ l: [String: Any]) -> RideAutoStopPolicy.Link {
            if !(l["up"] as! Bool) { return .down(RideAutoStopPolicy.Loss(rawValue: l["loss"] as! String)!) }
            return .up(profile: l["profile"] as? String, serial: l["serial"] as? String, transport: Int(R.int(l["transport"])!),
                       frameMono: R.int(l["frame"])!, motionMono: R.int(l["motion"])!, speedRaw: Int(R.int(l["speed"])!), driving: Int(R.int(l["driving"])!),
                       switchedOff: l["switchedOff"] as! Bool, awaitingPush: l["awaitingPush"] as! Bool, pushMono: R.int(l["push"])!)
        }
        var checked = 0
        for sequence in section["sequences"] as! [[String: Any]] {
            let policy = RideAutoStopPolicy(rideId: "ride-one", profile: "one", serial: "X2538SYNTHETIC0001")!
            var last: Int64 = 1
            for (i, step) in (sequence["steps"] as! [[String: Any]]).enumerated() {
                let now = R.int(step["now"]) ?? last, at = "\(sequence["name"]!) step \(i) \(step["op"]!)"
                switch step["op"] as! String {
                case "connected":
                    policy.connected(now: now, boundProfile: step["profile"] as? String, transportSerial: step["serial"] as? String,
                                     transport: Int(R.int(step["transport"])!), frameMono: R.int(step["frame"])!, motionMono: R.int(step["motion"])!,
                                     speedRaw: Int(R.int(step["speed"])!), driving: Int(R.int(step["driving"])!),
                                     odometerKm: R.double(step["odometer"])!, tripKm: R.double(step["trip"])!)
                case "disconnected": policy.disconnected(now: now, loss: RideAutoStopPolicy.Loss(rawValue: step["loss"] as! String))
                case "scooterOff": policy.scooterOff(now: now, pushMono: R.int(step["push"])!, frameMono: R.int(step["frame"])!)
                case "distance": policy.distance(now: now, odometerKm: R.double(step["odometer"])!, tripKm: R.double(step["trip"])!)
                case "awaitingPush": policy.awaitingPush(now: now)
                case "reset": policy.reset()
                case "due": XCTAssertEqual(policy.due(now: now), step["result"] as? Bool, at)
                case "dueQuiet": XCTAssertEqual(policy.dueQuiet(now: now), step["result"] as? Bool, at)
                case "dueNoMotion": XCTAssertEqual(policy.dueNoMotion(now: now), step["result"] as? Bool, at)
                case "observe", "dueLink":
                    let l = link(step["link"] as! [String: Any])
                    XCTAssertEqual(RideAutoStopPolicy.mayEnd(l), step["mayEnd"] as? Bool, at)
                    XCTAssertEqual(l.recordsReadings, step["recordsReadings"] as? Bool, at)
                    if step["op"] as! String == "observe" { policy.observe(now: now, link: l) }
                    else { XCTAssertEqual(policy.due(now: now, link: l).rawValue, step["result"] as? String, at) }
                default: XCTFail("unknown op")
                }
                if step["op"] as! String != "reset" { last = now }
                let e = step["expect"] as! [Any]
                XCTAssertEqual(policy.armed, e[0] as? Bool, at)
                XCTAssertEqual(policy.parkedArmed, e[1] as? Bool, at)
                XCTAssertEqual(policy.quietArmed, e[2] as? Bool, at)
                XCTAssertEqual(policy.quiet.rawValue, e[3] as? String, at)
                XCTAssertEqual(policy.quietSince, R.int(e[4]), at)
                XCTAssertEqual(policy.noMotionArmed, e[5] as? Bool, at)
                XCTAssertEqual(policy.noMotionSince, R.int(e[6]), at)
                XCTAssertEqual(policy.remainingMs(last), R.int(e[7]), at)
                XCTAssertEqual(policy.seenOffWhileLinked, e[8] as? Bool, at)
                XCTAssertEqual(policy.switchedOffCountdown, e[9] as? Bool, at)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 2000)
        XCTAssertNil(RideAutoStopPolicy(rideId: "", profile: "one", serial: "X"))
    }

    func testRideChargeRuleMatchesJava() throws {
        let section = try R.json()["chargeRule"] as! [String: Any]
        for c in section["saveDue"] as! [[String: Any]] {
            XCTAssertEqual(RideChargeRule.saveDue(seenMs: R.int(c["seen"])!, savedMs: R.int(c["saved"])!, savedCharging: c["savedCharging"] as! Bool,
                                                  live: R.liveBool(c["live"])), c["expect"] as? Bool, "\(c)")
        }
        for c in section["exemptOf"] as! [[String: Any]] {
            let stored = c["stored"] as! String
            XCTAssertEqual(RideChargeRule.Exempt.of(stored == "null" ? nil : stored).rawValue, c["expect"] as? String)
        }
        for sequence in section["sequences"] as! [[String: Any]] {
            let rule = RideChargeRule()
            for step in sequence["steps"] as! [[String: Any]] {
                let now = R.int(step["now"])!, ride = step["ride"] as? String, profile = step["profile"] as? String
                switch step["op"] as! String {
                case "observe": rule.observe(profile: profile, live: R.liveBool(step["live"]), nowMs: now)
                case "rideStarted":
                    XCTAssertEqual(rule.rideStarted(ride, startMs: now, byHand: step["byHand"] as! Bool, live: R.liveBool(step["live"])).rawValue,
                                   step["result"] as? String)
                case "rideRecovered":
                    let stored = step["stored"] as! String
                    rule.rideRecovered(ride, startMs: now, stored: stored == "null" ? nil : RideChargeRule.Exempt(rawValue: stored))
                case "endsRide":
                    XCTAssertEqual(rule.endsRide(ride, live: R.liveBool(step["live"]), readingMs: R.int(step["reading"])!, movingFast: step["movingFast"] as! Bool),
                                   step["result"] as? Bool, "\(step)")
                case "stopTried": rule.stopTried(ride)
                case "restoreWait":
                    XCTAssertEqual(rule.restoreWait(step["saved"] as? String, bootCount: Int(R.int(step["boot"])!), nowMs: now), step["result"] as? Bool, "\(step)")
                default:
                    XCTAssertEqual(rule.blocksAutoRecord(profile: profile, nowMs: now, movingFast: step["movingFast"] as! Bool), step["result"] as? Bool, "\(step)")
                }
                let e = step["expect"] as! [String: Any]
                XCTAssertEqual(rule.chargingSeenMs, R.int(e["chargingSeenMs"]), "\(step)")
                XCTAssertEqual(rule.savedWait(bootCount: 4, charging: true), R.string(e["savedWaitC"]))
                XCTAssertEqual(rule.savedWait(bootCount: 4, charging: false), R.string(e["savedWaitE"]))
                XCTAssertEqual(rule.tracks("r1"), e["tracksR1"] as? Bool)
                XCTAssertEqual(rule.exempt("r1").rawValue, e["exemptR1"] as? String)
                XCTAssertEqual(rule.exempt("r2").rawValue, e["exemptR2"] as? String)
                XCTAssertEqual(rule.exempt(nil).rawValue, e["exemptNull"] as? String)
            }
        }
    }

    final class MemoryStore: RideAutoEnds.Store {
        var count: Int64
        var counted: String?
        init(count: Int64, counted: String?) { self.count = count; self.counted = counted }
        func save(count: Int64, counted: String) { self.count = count; self.counted = counted }
    }

    func testRideAutoEndsMatchesJava() throws {
        var checked = 0
        for c in try R.json()["autoEnds"] as! [[String: Any]] {
            let store = MemoryStore(count: R.int(c["count"])!, counted: R.string(c["counted"]))
            let ends = RideAutoEnds(store: store)
            for step in c["steps"] as! [[String: Any]] {
                if step["op"] as! String == "stopped" { ends.stopped(step["id"] as! String) } else { ends.reconcile(step["ids"] as! [String]) }
                let e = step["expect"] as! [String: Any]
                XCTAssertEqual(ends.count, R.int(e["count"]))
                XCTAssertEqual(store.counted, R.string(e["counted"]))
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 50)
    }

    func testRideTotalsMatchJava() throws {
        let section = try R.json()["totals"] as! [String: Any]
        for c in section["firstDayOfWeek"] as! [[String: Any]] {
            XCTAssertEqual(Int64(RideTotals.firstDayOfWeek(fw: c["fw"] as? String, fallback: 0)), R.int(c["expect"]))
        }
        for c in section["cases"] as! [[String: Any]] {
            let zone = TimeZone(identifier: c["zone"] as! String)!, now = R.int(c["now"])!, first = Int(R.int(c["firstDayOfWeek"])!)
            let label = "\(c["zone"]!) at \(now)"
            let rides = (c["rides"] as! [[Any]]).map { RideTotals.Ride(startWallMs: R.int($0[0])!, km: R.double($0[1]), elapsedMs: R.int($0[2])!) }
            let e = c["expect"] as! [String: Any]
            XCTAssertEqual(RideTotals.bounds(now: now, zone: zone, firstDayOfWeek: first), (e["bounds"] as! [NSNumber]).map { $0.int64Value }, label)
            let periods = RideTotals.of(rides, now: now, zone: zone, firstDayOfWeek: first)
            for (p, ep) in zip(periods, e["periods"] as! [[String: Any]]) {
                XCTAssertEqual(Int64(p.rides), R.int(ep["rides"]), label)
                XCTAssertTrue(R.same(p.km, R.double(ep["km"])), label)
                XCTAssertEqual(p.elapsedMs, R.int(ep["elapsedMs"]), label)
                XCTAssertEqual(Int64(p.measured), R.int(ep["measured"]), label)
                XCTAssertEqual(RideTotals.distance(p).rawValue, ep["distance"] as? String, label)
                let shown = ep["shown"] as! [String: Any]
                for units in ["mi", "km", "dual"] { XCTAssertTrue(R.formatted(RideText.distance(p.km, units: units, decimals: 1), shown[units]), label) }
            }
        }
    }

    func testLadderAndAveragesMatchJava() throws {
        let json = try R.json()
        for c in json["ladder"] as! [[String: Any]] {
            let fits = c["fits"] as! [Bool]
            let choice = RideTotalsLadder.choose(dual: c["dual"] as! Bool) { fits[$0] }
            let e = c["expect"] as! [String: Any]
            XCTAssertEqual(Int64(choice.rung), R.int(e["rung"]))
            XCTAssertEqual(choice.wrap, e["wrap"] as? Bool)
            XCTAssertEqual(Int64(choice.layout[0]), R.int(e["columns"]))
        }
        for c in json["averages"] as! [[String: Any]] {
            let speed = RideAverages.speedKmh(stored: R.double(c["stored"]), movingStored: R.double(c["movingStored"]), distanceKm: R.double(c["distanceKm"]),
                                              movingMs: R.int(c["movingMs"])!, shownElapsedMs: R.int(c["shownElapsedMs"])!)
            XCTAssertTrue(R.same(speed, R.double(c["expect"])), "\(c)")
        }
    }
}
