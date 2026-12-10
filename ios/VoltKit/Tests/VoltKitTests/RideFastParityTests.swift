// Replays the FAST-row golden cases (ios/Parity/rides-fast-v1.json, written by tests/ParityExportRideFast.java from Volt's
// Java; Android #1053 and #1057): every reader of a journal with FAST rows (the replay, the tail repair, the full detail
// and the expanded chart's merge), torn tails cut at many offsets (the replay and repair-then-replay each match Java's at
// every cut: readers agree), the writer byte for byte (FAST rows after their frame, a FAST write that fails cut back, a
// cut that fails applied by the next write or a rename), and FastRecording's confirm, drop, expiry, cap and close rules.
// A ride's summary is compared as Java's digest (every Summary field but its id, scooter, name and notes, then stopped).
import Foundation
import XCTest
@testable import VoltKit

final class RideFastParityTests: XCTestCase {
    private static var cached: [String: Any]?
    private func json() throws -> [String: Any] {
        if let cached = RideFastParityTests.cached { return cached }
        let loaded = try Parity.load("rides-fast-v1.json")
        RideFastParityTests.cached = loaded
        return loaded
    }
    private var folders: [URL] = []
    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ride-fast-parity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    /// Java's summary digest (ParityExportRideFast.digest) from the iPhone's ReplayDigest fields.
    static func digest(_ s: RideStore.Summary, stopped: Bool) -> String {
        let skipped: Set<String> = ["id", "scooterId", "label", "notes", "readings", "gaps", "keep"]
        var text = ""
        for (key, value) in ReplayDigest.rideFields(s, stopped: stopped, keep: "") where !skipped.contains(key) {
            text += key + "=" + value + ";"
        }
        return ReplayDigest.hash(text)
    }
    private func checkSummary(_ a: RideStore.Accumulator?, _ expect: Any?, _ why: String) {
        guard let expect = expect as? [String: Any] else { XCTAssertNil(a, "\(why): Java reads nothing"); return }
        guard let a else { XCTFail("\(why): the iPhone reads nothing"); return }
        let s = RideStore.Summary(a)
        XCTAssertEqual(s.sampleCount, (expect["sampleCount"] as! NSNumber).int64Value, "\(why): frames")
        XCTAssertTrue(R.same(s.maximumSpeedKmh, R.double(expect["maximumSpeedKmh"])), "\(why): max speed \(String(describing: s.maximumSpeedKmh))")
        XCTAssertTrue(R.same(s.peakAbsolutePowerW, R.double(expect["peakAbsolutePowerW"])), "\(why): peak power")
        XCTAssertTrue(R.same(s.maximumAbsoluteCurrentA, R.double(expect["maximumAbsoluteCurrentA"])), "\(why): max current")
        XCTAssertEqual(RideFastParityTests.digest(s, stopped: a.stopped), expect["digest"] as? String, "\(why): every summary field")
    }
    private static func bytes(_ text: String) -> Int { text.utf8.count }

    // ---------------------------------------------------------------- journals and readers

    func testJournalsReadAsJavaReadsThem() throws {
        let journals = try json()["journals"] as! [[String: Any]]
        XCTAssertEqual(journals.count, 8)
        for j in journals {
            let name = j["name"] as! String, text = j["text"] as! String
            let replay = try RideJournal.replay(text, id: "00000000-0000-4000-8000-0000000000a1")
            checkSummary(replay, j["replay"], name)
            // repairTail, from text and on a file (the recording's and a rename's repair).
            let repaired = try RideJournal.repaired(text)
            XCTAssertEqual(RideFastParityTests.bytes(repaired), (j["repairedBytes"] as! NSNumber).intValue, "\(name): repaired length")
            XCTAssertEqual(ReplayDigest.hash(repaired), j["repairedHash"] as? String, "\(name): repaired bytes")
            let dir = try folder(), file = dir.appendingPathComponent("00000000-0000-4000-8000-0000000000a2.csv")
            try Data(text.utf8).write(to: file)
            try RideJournal.repair(file: file)
            XCTAssertEqual(ReplayDigest.hash(String(decoding: try Data(contentsOf: file), as: UTF8.self)), j["repairedHash"] as? String, "\(name): repair(file:)")
            guard let detailExpect = j["detail"] as? [String: Any], let replay else { continue }
            let journal = dir.appendingPathComponent("00000000-0000-4000-8000-0000000000a1.csv")
            try Data(text.utf8).write(to: journal)
            let (length, modified) = try XCTUnwrap(RideFileTime.of(journal))
            let detail = try RideLibrary.fullDetail((journal, length, modified), id: "00000000-0000-4000-8000-0000000000a1")
            checkDetail(detail, detailExpect, name)
            let summary = RideStore.Summary(replay)
            for chart in j["charts"] as! [[String: Any]] {
                let miles = chart["miles"] as! Bool, regen = chart["inferRegen"] as! Bool
                let lines = RideChartData.forRide(detail: detail, phone: nil, miles: miles, inferRegen: regen, ride: summary, temperatureUnit: nil)
                let plain = RideChartData.forRide(detail.points, phone: nil, miles: miles, fullDetail: true, inferRegen: regen, ride: summary,
                                                  temperatureUnit: nil)
                XCTAssertEqual(lines.count, plain.count)
                var merged = Set<Int>()
                for e in chart["lines"] as! [[String: Any]] {
                    let position = (e["position"] as! NSNumber).intValue
                    let line = lines[position]
                    if e["merged"] as! Bool { merged.insert(position) }
                    checkLine(line, e, "\(name) miles \(miles) regen \(regen) \(line.key)")
                }
                // Every line Java didn't merge is drawn exactly as the points-only chart draws it.
                for i in lines.indices where !merged.contains(i) {
                    XCTAssertEqual(lines[i].values, plain[i].values, "\(name): \(lines[i].key) unchanged")
                }
            }
        }
    }

    private func checkDetail(_ d: RideStore.Detail, _ e: [String: Any], _ why: String) {
        XCTAssertEqual(d.points.count, (e["points"] as! NSNumber).intValue, "\(why): points")
        let speedRead = (e["speedRead"] as! [NSNumber]).map(\.int64Value), electricalRead = (e["electricalRead"] as! [NSNumber]).map(\.int64Value)
        XCTAssertEqual(d.points.indices.map { d.readMono($0, speed: true) }, speedRead, "\(why): speed reading clocks")
        XCTAssertEqual(d.points.indices.map { d.readMono($0, speed: false) }, electricalRead, "\(why): voltage reading clocks")
        for (name, line) in [("speed", d.speed), ("voltage", d.voltage), ("power", d.power)] {
            let expect = e[name] as! [[Any]]
            XCTAssertEqual(line.count, expect.count, "\(why): FAST \(name) samples")
            for (i, x) in expect.enumerated() where i < line.count {
                XCTAssertEqual(line.elapsedMs[i], (x[0] as! NSNumber).int64Value, "\(why): \(name) \(i) time")
                XCTAssertTrue(R.same(Double(line.values[i]), Parity.double(x[1])), "\(why): \(name) \(i) value")
                XCTAssertEqual(line.segments[i], (x[2] as! NSNumber).intValue, "\(why): \(name) \(i) segment")
                XCTAssertEqual(line.frames[i], (x[3] as! NSNumber).intValue, "\(why): \(name) \(i) frame")
            }
        }
    }

    private func checkLine(_ line: RideChartData.Series, _ e: [String: Any], _ why: String) {
        XCTAssertEqual(line.key, e["key"] as? String, why)
        XCTAssertEqual(line.index, (e["index"] as! NSNumber).intValue, why)
        XCTAssertTrue(R.same(line.min, Parity.double(e["min"])), "\(why): min")
        XCTAssertTrue(R.same(line.max, Parity.double(e["max"])), "\(why): max")
        XCTAssertEqual(line.endTime, (e["endTime"] as! NSNumber).int64Value, "\(why): end")
        XCTAssertEqual(line.typicalIntervalMs, (e["typicalIntervalMs"] as! NSNumber).int64Value, "\(why): typical interval")
        XCTAssertEqual(line.directionInferred, e["directionInferred"] as? Bool, "\(why): inferred direction")
        let values = e["values"] as! [[Any]]
        XCTAssertEqual(line.values.count, values.count, "\(why): values")
        for (i, v) in values.enumerated() where i < line.values.count {
            let got = line.values[i]
            XCTAssertEqual(got.time, (v[0] as! NSNumber).int64Value, "\(why): value \(i) time")
            XCTAssertTrue(R.same(got.value, v[1] is NSNull ? nil : Parity.double(v[1])), "\(why): value \(i)")
            XCTAssertEqual(got.segment, (v[2] as! NSNumber).intValue, "\(why): value \(i) segment")
        }
        for s in e["samples"] as! [[Any]] {
            let time = Parity.double(s[0])!
            let got = line.sampleAt(time)
            if s[1] is NSNull { XCTAssertNil(got, "\(why): readout at \(time)"); continue }
            XCTAssertEqual(got?.time, (s[1] as! NSNumber).int64Value, "\(why): readout at \(time)")
            XCTAssertTrue(R.same(got?.value, s[2] is NSNull ? nil : Parity.double(s[2])), "\(why): readout value at \(time)")
        }
        for draw in e["draw"] as! [[String: Any]] {
            let from = Parity.double(draw["from"])!, to = Parity.double(draw["to"])!
            XCTAssertEqual(line.drawIndices(from, to, columns: (draw["columns"] as! NSNumber).intValue), (draw["expect"] as! [NSNumber]).map(\.intValue),
                           "\(why): drawn \(from)...\(to)")
        }
    }

    /// Readers agree: cut every journal at Java's offsets; the replay, and the repair then the replay, each match Java's.
    func testTornTailsAgreeWithJava() throws {
        var cuts = 0
        for j in try json()["journals"] as! [[String: Any]] {
            let name = j["name"] as! String, utf8 = Array((j["text"] as! String).utf8)
            for c in j["cuts"] as! [[String: Any]] {
                let at = (c["at"] as! NSNumber).intValue
                let part = String(decoding: utf8.prefix(at), as: UTF8.self)
                checkSummary(try RideJournal.replay(part, id: "00000000-0000-4000-8000-0000000000a3"), c["replay"], "\(name) cut at \(at)")
                checkSummary(try RideJournal.replay(try RideJournal.repaired(part), id: "00000000-0000-4000-8000-0000000000a4"), c["repaired"],
                             "\(name) cut at \(at), repaired")
                cuts += 1
            }
        }
        XCTAssertGreaterThan(cuts, 400)
    }

    /// Spec cases 10 and 11 (Android's tornTailsAgreeEverywhere (4)): an iPhone build before this one reads these journals
    /// as if their FAST rows weren't there (its RowReader's `default: return nil` touches no frame). At every cut, that
    /// view equals this build's in every Summary field but Max speed, peak power and max current, with the same frames; a
    /// journal without FAST rows reads exactly the same.
    func testAnOlderReaderDiffersOnlyInMaxAndPeaks() throws {
        let q2: Set<String> = ["maximumSpeedKmh", "peakAbsolutePowerW", "maximumAbsoluteCurrentA"]
        func view(_ text: String) throws -> [String]? {
            guard let a = try RideJournal.replay(text, id: "00000000-0000-4000-8000-0000000000a5") else { return nil }
            return ReplayDigest.rideFields(RideStore.Summary(a), stopped: a.stopped, keep: "").filter { !q2.contains($0.0) && $0.0 != "id" }.map { $0.0 + "=" + $0.1 }
        }
        func older(_ text: String) -> String {
            // FAST rows go; the rest stay with their own line ends (an unended last row is discarded by both readers).
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var out = ""
            for (i, line) in lines.enumerated() where !line.hasPrefix("1,FAST,") { out += line + (i < lines.count - 1 ? "\n" : "") }
            return out
        }
        var cuts = 0
        for j in try json()["journals"] as! [[String: Any]] {
            let name = j["name"] as! String, text = j["text"] as! String, utf8 = Array(text.utf8)
            XCTAssertEqual(try view(text), try view(older(text)), "\(name): whole journal")
            if !text.contains("1,FAST,") { XCTAssertEqual(try RideJournal.replay(text, id: "x").map { RideFastParityTests.digest(RideStore.Summary($0), stopped: $0.stopped) },
                                                          (j["replay"] as? [String: Any])?["digest"] as? String, "\(name): no FAST rows, read exactly as before") }
            for c in j["cuts"] as! [[String: Any]] {
                let part = String(decoding: utf8.prefix((c["at"] as! NSNumber).intValue), as: UTF8.self)
                XCTAssertEqual(try view(part), try view(older(part)), "\(name) cut at \(c["at"]!)")
                cuts += 1
            }
        }
        XCTAssertGreaterThan(cuts, 400)
    }

    // ---------------------------------------------------------------- the writer

    func testWriterMatchesJavaByteForByte() throws {
        for scenario in try json()["writer"] as! [[String: Any]] {
            let number = (scenario["scenario"] as! NSNumber).intValue
            let dir = try folder()
            let library = try RideLibrary(directory: dir.appendingPathComponent("rides", isDirectory: true))
            try library.setCurrentDirection(.POSITIVE_IS_DRAW)
            var id = ""
            for op in scenario["ops"] as! [[String: Any]] {
                func long(_ key: String) -> Int64 { (op[key] as! NSNumber).int64Value }
                let why = "scenario \(number) \(op["op"] as! String)"
                switch op["op"] as! String {
                case "start":
                    id = try library.start(scooterId: op["scooter"] as! String, label: op["label"] as! String, wallMs: long("wall"), monoMs: long("mono"),
                                           timeZone: "UTC")
                case "room": library.appendRoomForTests = long("bytes")
                case "cutFail": library.cutFailuresForTests = Int(long("count"))
                case "sample":
                    let readings: [(key: String, reading: RideJournal.Reading?)] = (op["readings"] as! [[Any]]).map { r in
                        (r[0] as! String, RideJournal.Reading(number: r[1] is NSNull ? nil : Parity.double(r[1]), text: nil, unit: r[2] as? String,
                                                              sourceCmd: (r[3] as! NSNumber).intValue, updatedMonoMs: (r[4] as! NSNumber).int64Value))
                    }
                    let fast: [RideStore.Fast] = (op["fast"] as! [[Any]]).map { f in
                        let landed = (f[3] as! NSNumber).int64Value, asked = (f[4] as! NSNumber).int64Value
                        return f[0] as! Bool ? RideStore.Fast.speed(Parity.double(f[1])!, landedMonoMs: landed, askedMonoMs: asked)
                            : RideStore.Fast.power(volts: Parity.double(f[1])!, amps: Parity.double(f[2])!, landedMonoMs: landed, askedMonoMs: asked)
                    }
                    var threw = false
                    do { try library.sample(wallMs: long("wall"), monoMs: long("mono"), readings: readings, fast: fast) } catch { threw = true }
                    XCTAssertEqual(threw, op["threw"] as? Bool, why)
                    checkSummary(library.active, op["active"], "\(why) at \(long("mono")): the recording's own summary")
                    let text = String(decoding: try Data(contentsOf: try library.journal(id)), as: UTF8.self)
                    XCTAssertEqual(RideFastParityTests.bytes(text), Int(long("journalBytes")), "\(why) at \(long("mono")): journal length")
                    XCTAssertEqual(ReplayDigest.hash(text), op["journalHash"] as? String, "\(why) at \(long("mono")): journal bytes")
                    // The recording's summary is exactly what a replay of its journal gives (active equals replay).
                    if let active = library.active, let replay = try RideJournal.replay(text, id: id) {
                        XCTAssertEqual(RideFastParityTests.digest(RideStore.Summary(active), stopped: false),
                                       RideFastParityTests.digest(RideStore.Summary(replay), stopped: false), "\(why): active equals replay")
                    }
                case "gap": try library.markGap(wallMs: long("wall"), monoMs: long("mono"), reason: op["reason"] as! String)
                case "heartbeat": try library.heartbeat(wallMs: long("wall"), monoMs: long("mono"))
                case "note": try library.setNotes(op["text"] as? String)
                case "rename": try library.rename(id: id, name: op["name"] as? String)
                case "stop": try library.stop(wallMs: long("wall"), monoMs: long("mono"))
                default: XCTFail("unknown op \(op)")
                }
            }
            let text = String(decoding: try Data(contentsOf: try library.journal(id)), as: UTF8.self)
            XCTAssertEqual(text, scenario["journal"] as? String, "scenario \(number): the journal, byte for byte")
            checkSummary(try RideJournal.replay(text, id: id), scenario["replay"], "scenario \(number): replay")
        }
    }

    // ---------------------------------------------------------------- FastRecording

    func testFastRecordingMatchesJava() throws {
        for sequence in try json()["recording"] as! [[String: Any]] {
            let r = FastRecording()
            let number = (sequence["sequence"] as! NSNumber).intValue
            for (i, op) in (sequence["ops"] as! [[String: Any]]).enumerated() {
                func long(_ key: String) -> Int64 { (op[key] as! NSNumber).int64Value }
                func dbl(_ key: String) -> Double { Parity.double(op[key])! }
                let why = "sequence \(number) op \(i) \(op["op"] as! String)"
                switch op["op"] as! String {
                case "offerSpeed": XCTAssertEqual(r.offerSpeed(dbl("kmh"), long("ask"), long("land")), op["expect"] as? Bool, why)
                case "offerPower": XCTAssertEqual(r.offerPower(dbl("volts"), dbl("amps"), long("ask"), long("land")), op["expect"] as? Bool, why)
                case "speedPush": r.speedPush(dbl("kmh"), long("ms"))
                case "powerPush": r.powerPush(dbl("volts"), dbl("amps"), long("ms"))
                case "expire": r.expire(long("ms"))
                case "drain":
                    let got = r.drain(long("until")), expect = op["expect"] as! [[Any]]
                    XCTAssertEqual(got.count, expect.count, why)
                    for (f, x) in zip(got, expect) {
                        XCTAssertEqual(f.isSpeed, x[0] as? Bool, why)
                        XCTAssertTrue(R.same(f.isSpeed ? f.speedKmh : f.voltageV, Parity.double(x[1])), why)
                        XCTAssertTrue(R.same(f.isSpeed ? .nan : f.currentA, Parity.double(x[2])), why)
                        XCTAssertEqual(f.landedMonoMs, (x[3] as! NSNumber).int64Value, why)
                        XCTAssertEqual(f.askedMonoMs, (x[4] as! NSNumber).int64Value, why)
                    }
                case "keep":
                    r.keep(op["speed"] as! Bool, op["enabled"] as! Bool, FastSpeedReads.Stop(rawValue: op["stop"] as! String)!, op["struck"] as! Bool,
                           op["showing"] as! Bool)
                case "clear": r.clear()
                case "open": r.open()
                case "write": r.write(long("ms"))
                case "asked": r.asked(op["busy"] as! Bool, long("ms"))
                default: XCTFail("unknown op \(op)")
                }
                XCTAssertEqual("\(r.waiting(true)),\(r.waiting(false)),\(r.closed(true)),\(r.closed(false))", op["state"] as? String, why)
            }
            XCTAssertEqual(r.confirmedCount, (sequence["confirmed"] as! NSNumber).int64Value, "sequence \(number) confirmed")
            XCTAssertEqual(r.droppedCount, (sequence["dropped"] as! NSNumber).int64Value, "sequence \(number) dropped")
            XCTAssertEqual(r.expiredCount, (sequence["expired"] as! NSNumber).int64Value, "sequence \(number) expired")
            XCTAssertEqual(r.crossedCount, (sequence["crossed"] as! NSNumber).int64Value, "sequence \(number) crossed")
            XCTAssertEqual(r.thinnedCount, (sequence["thinned"] as! NSNumber).int64Value, "sequence \(number) thinned")
        }
    }
}
