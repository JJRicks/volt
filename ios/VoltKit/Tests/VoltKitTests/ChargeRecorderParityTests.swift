// Replays ios/Parity/charge-recorder-v1.json (tests/ParityExportChargeRecorder.java) against VoltKit's charge recorder:
// the same operations write the same journal bytes; Java's journals read to the same facts and evidence; the same folders
// recover, rotate, compress (byte for byte, SHA-256), list, export and teach the same curves. Every comparison is exact:
// nothing here passes through exp, log, pow or sqrt.
#if canImport(CryptoKit)
#if canImport(CryptoKit)
import CryptoKit
#endif
#endif
import XCTest
@testable import VoltKit

enum ChargeRecorderParity {
    typealias Store = ChargeSessionStore
    static let WALL: Int64 = 1_800_000_000_000, MONO: Int64 = 1_000_000
    static func load() throws -> [String: Any] { try Parity.load("charge-recorder-v1.json") }

    static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("charge-parity-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func int64(_ value: Any?) -> Int64 { (value as! NSNumber).int64Value }
    static func charger(_ value: Any?) -> Store.Charger? { (value as? String).flatMap(Store.Charger.init(rawValue:)) }
    static func source(_ value: Any?) -> Store.LabelSource? { (value as? String).flatMap(Store.LabelSource.init(rawValue:)) }
    static func javaName<T: RawRepresentable>(_ value: T?) -> String where T.RawValue == String { value?.rawValue ?? "null" }
    static func bits(_ value: Double?) -> String { value.map { String(format: "%016llx", $0.bitPattern) } ?? "null" }
    #if canImport(CryptoKit)
    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    #else
    // Linux CI (no CryptoKit): VoltKit's Linux-only SHA-256, held to FIPS 180-4 by LinuxTestCryptoTests.
    static func sha256(_ data: Data) -> String { LinuxTestSHA256.hash([UInt8](data)).map { String(format: "%02x", $0) }.joined() }
    #endif

    static func value(_ json: Any?) -> Store.Value? {
        guard let json = json as? [String: Any] else { return nil }
        return Store.Value(Parity.double(json["value"]), mono: int64(json["mono"]), source: (json["source"] as! NSNumber).intValue)
    }
    static func frame(_ json: [String: Any]) -> Store.Frame {
        Store.Frame(wall: int64(json["wall"]), mono: int64(json["mono"]), state: value(json["state"]), soc: value(json["soc"]),
                    voltage: value(json["voltage"]), current: value(json["current"]), temperature: value(json["temperature"]))
    }
    static func estimate(_ json: Any?) -> Store.Estimate? {
        guard let json = json as? [String: Any] else { return nil }
        return Store.Estimate(version: json["version"] as! String, remainingMinutesToFull: Parity.double(json["full"]),
                              remainingMinutesToLimit: Parity.double(json["limit"]), targetPercent: Parity.double(json["target"]),
                              fullSource: (json["fullSource"] as? String).flatMap(Store.Source.init(rawValue:)),
                              limitSource: (json["limitSource"] as? String).flatMap(Store.Source.init(rawValue:)),
                              learnedSessions: (json["sessions"] as! NSNumber).intValue)
    }
    /// A generated frame: "s|c,offset,wallShift,state,soc,volts,amps,temperature,estimate" (Java's Double.toString text).
    static func compact(_ line: String) -> (frame: Store.Frame, estimate: Store.Estimate?, completion: Bool) {
        let p = line.components(separatedBy: ",")
        let offset = Int64(p[1])!, shift = Int64(p[2])!, mono = MONO + offset
        func v(_ text: String) -> Store.Value { Store.Value(Double(text)!, mono: mono, source: 0x72) }
        let frame = Store.Frame(wall: WALL + offset + shift, mono: mono, state: v(p[3]), soc: v(p[4]), voltage: v(p[5]), current: v(p[6]),
                                temperature: p[7].isEmpty ? nil : v(p[7]))
        var estimate: Store.Estimate?
        if p[8] != "-" {
            let e = p[8].components(separatedBy: "|")
            estimate = Store.Estimate(version: e[0], remainingMinutesToFull: e[1].isEmpty ? nil : Double(e[1]),
                                      remainingMinutesToLimit: e[2].isEmpty ? nil : Double(e[2]), targetPercent: e[3].isEmpty ? nil : Double(e[3]),
                                      fullSource: Store.Source(rawValue: e[4]), limitSource: Store.Source(rawValue: e[5]), learnedSessions: Int(e[6])!)
        }
        return (frame, estimate, p[0] == "c")
    }

    /// Recording names as the cases give them: "r<order>:<mark 14><marks 19-20 or xx>.<suffix>".
    final class Names {
        var keys: [String: String] = [:]
        func norm(_ file: String) -> String {
            let u = Array(file.utf16)
            let key = String(decoding: u[0..<8], as: UTF16.self)
            if keys[key] == nil { keys[key] = "r\(keys.count)" }
            let audit = u[19] >= 0x30 && u[19] <= 0x32
            let marks = String(decoding: [u[14]] + (audit ? [u[19], u[20]] : Array("xx".utf16)), as: UTF16.self)
            return keys[key]! + ":" + marks + String(decoding: u[36...], as: UTF16.self)
        }
        func listing(_ dir: URL) -> String {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names.sorted() { _ = norm(name) }
            return names.map(norm).sorted().joined(separator: " ")
        }
    }

    /// Every journal the recorder runs saved, by "run/file".
    static func runJournals(_ json: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for run in json["recorder"] as! [[String: Any]] {
            for content in run["contents"] as! [[String: Any]] {
                result[(run["name"] as! String) + "/" + (content["name"] as! String)] = content["expect"] as? String
            }
        }
        return result
    }

    /// The journals read back, resolved to their text (ParityExportChargeRecorder.edited).
    static func texts(_ json: [String: Any]) -> [String] {
        let runs = runJournals(json)
        var texts: [String] = []
        for entry in json["journals"] as! [[String: Any]] {
            let source = entry["source"] as! [String]
            switch source[0] {
            case "run": texts.append(runs[source[1]]!)
            case "text": texts.append(source[1])
            default:
                var text = texts[0]
                var i = 1
                while i < source.count {
                    let kind = source[i]; i += 1
                    switch kind {
                    case "all": text = text.replacingOccurrences(of: source[i], with: source[i + 1]); i += 2
                    case "first":
                        if let range = text.range(of: source[i]) { text.replaceSubrange(range, with: source[i + 1]) }
                        i += 2
                    case "chop": text.removeLast()
                    case "append": text += source[i]; i += 1
                    case "v1":
                        let lines = text.components(separatedBy: "\n")
                        var v1 = lines[0].replacingOccurrences(of: "charge-v2", with: "charge-v1") + "\n"
                        for line in lines.dropFirst() {
                            let p = line.components(separatedBy: ",")
                            if p[0] == "s" { v1 += p[0..<9].joined(separator: ",") + "\n" }
                        }
                        text = v1 + "end,COMPLETE\n"
                    default: XCTFail("unknown edit \(kind)")
                    }
                }
                texts.append(text)
            }
        }
        return texts
    }
}

final class ChargeRecorderParityTests: XCTestCase {
    typealias Store = ChargeSessionStore
    typealias P = ChargeRecorderParity

    func testRecorderRunsWriteJavasJournals() throws {
        let json = try P.load()
        var checked = 0
        for run in json["recorder"] as! [[String: Any]] {
            let name = run["name"] as! String
            let dir = P.temporaryFolder()
            defer { try? FileManager.default.removeItem(at: dir) }
            let library = try ChargeLibrary(directory: dir, rules: (run["rules"] as! String) == "auto" ? ChargeAutoRecordPolicy.keep : nil)
            let recorder = ChargeRecorder(library: library)
            var next = 0
            recorder.newId = { next += 1; return String(format: "%08x-0000-4000-8000-000000000000", next) }
            let names = P.Names()
            for (index, op) in (run["ops"] as! [[String: Any]]).enumerated() {
                let context = "\(name) op \(index) \(op["op"]!)"
                var result = "ok"
                switch op["op"] as! String {
                case "batch":
                    result = ""
                    for line in op["frames"] as! [String] {
                        let f = P.compact(line)
                        let r = f.completion ? try recorder.sampleCompletion(f.frame, estimate: f.estimate) : try recorder.sample(f.frame, estimate: f.estimate)
                        result += r ? "1" : "0"
                    }
                case "sample": result = String(try recorder.sample(P.frame(op["frame"] as! [String: Any]), estimate: P.estimate(op["estimate"])))
                case "sampleCompletion":
                    result = String(try recorder.sampleCompletion(P.frame(op["frame"] as! [String: Any]), estimate: P.estimate(op["estimate"])))
                case "start":
                    do { try recorder.start(profile: op["profile"] as! String, charger: P.charger(op["charger"])!, wall: P.int64(op["wall"]), mono: P.int64(op["mono"])) }
                    catch { result = "throws" }
                case "startAutomatic":
                    let audit = op["audit"] as! Bool
                    do {
                        try recorder.startAutomatic(profile: op["profile"] as! String, charger: P.charger(op["charger"])!, source: P.source(op["source"])!,
                                                    audit: audit, setting: P.charger(op["setting"]), detected: audit ? .some(P.charger(op["detected"])) : .none,
                                                    baseline: op["baseline"] as! Bool, wall: P.int64(op["wall"]), mono: P.int64(op["mono"]))
                    } catch { result = "throws" }
                case "stop": result = String(try recorder.stop(Store.Stop(rawValue: op["reason"] as! String)!))
                case "markGap": recorder.markGap()
                case "pause": try recorder.pause(wall: P.int64(op["wall"]), mono: P.int64(op["mono"]))
                case "resume": try recorder.resume(wall: P.int64(op["wall"]), mono: P.int64(op["mono"]))
                case "heartbeat": recorder.heartbeat(mono: P.int64(op["mono"]))
                case "chargerStopped":
                    result = try recorder.chargerStopped(wall: P.int64(op["wall"]), mono: P.int64(op["mono"]), maxMs: P.int64(op["max"])).rawValue
                case "holdsSchedulePause": result = String(recorder.holdsSchedulePause(op["scheduled"] as! Bool, mono: P.int64(op["mono"])))
                case "relabel":
                    result = String(try recorder.relabel(P.charger(op["to"])!, P.source(op["source"])!, auditDetection: op["auditDetection"] as! Bool))
                case "noteDetected": recorder.noteDetected(P.charger(op["detected"]))
                default: XCTFail("unknown op \(context)")
                }
                XCTAssertEqual(result, op["expect"] as? String, context)
                XCTAssertEqual(recorder.sampleCount, (op["samples"] as! NSNumber).intValue, context)
                XCTAssertEqual(recorder.lastFreshMono, P.int64(op["lastFresh"]), context)
                XCTAssertEqual(recorder.isActive, op["active"] as? Bool, context)
                XCTAssertEqual(recorder.paused, op["paused"] as? Bool, context)
                XCTAssertEqual(recorder.chargerPaused, op["chargerPaused"] as? Bool, context)
                XCTAssertEqual(P.javaName(recorder.labelSource), op["source"] as? String, context)
                XCTAssertEqual(recorder.automatic, op["automatic"] as? Bool, context)
                XCTAssertEqual(names.listing(dir), op["files"] as? String, context)
                checked += 1
            }
            let present = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            let contents = run["contents"] as! [[String: Any]]
            XCTAssertEqual(present.count, contents.count, name)
            for content in contents {
                let file = try XCTUnwrap(present.first { names.norm($0) == content["name"] as! String }, "\(name): \(content["name"]!)")
                let text = String(decoding: try Data(contentsOf: dir.appendingPathComponent(file)), as: UTF8.self)
                let expected = content["expect"] as! String
                if text != expected {
                    let a = text.components(separatedBy: "\n"), b = expected.components(separatedBy: "\n")
                    let line = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }
                    XCTFail("\(name) \(file): journal differs from Java's at line \(line?.offset ?? -1): \(line?.element.0 ?? "") vs \(line?.element.1 ?? "")")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 60)
    }

    func testJournalsReadAsJava() throws {
        let json = try P.load()
        let texts = P.texts(json)
        let entries = json["journals"] as! [[String: Any]]
        XCTAssertEqual(texts.count, entries.count)
        for (index, entry) in entries.enumerated() {
            let context = "journal \(index) \(entry["source"] as! [String])".prefix(120)
            let session = Store.Session.parse(Data(texts[index].utf8))
            guard let session else { XCTAssertEqual("unreadable", entry["expect"] as? String, String(context)); continue }
            XCTAssertEqual(Store.Facts.of(session).line(), entry["expect"] as? String, String(context))
            XCTAssertEqual(Store.Facts.parse(Store.Facts.of(session).line()), Store.Facts.of(session), String(context))
            XCTAssertEqual(session.observedCompletion(), (entry["observed"] as? NSNumber)?.int64Value, String(context))
            let usable = session.usableSteps(), expectUsable = entry["usable"] as! [String]
            XCTAssertEqual(usable.map { P.bits($0) }, expectUsable, String(context))
            XCTAssertEqual(session.gaugeCharge()?.map { P.bits($0) }, entry["gauge"] as? [String], String(context))
            let evidence = session.evidence()
            guard let expect = entry["evidence"] as? [String: Any] else { XCTAssertNil(evidence, String(context)); continue }
            let e = try XCTUnwrap(evidence, String(context))
            XCTAssertEqual(e.minutes.map { P.bits($0) }, expect["minutes"] as? [String], "\(context) minutes")
            XCTAssertEqual(e.watts.map { P.bits($0) }, expect["watts"] as? [String], "\(context) watts")
            XCTAssertEqual(e.outsideTemperature.map { $0 ? "1" : "0" }.joined(), expect["outside"] as? String, "\(context) outside")
            XCTAssertEqual(e.jump, (expect["jump"] as? [NSNumber])?.map { $0.intValue }, "\(context) jump")
            if let finishing = expect["finishing"] as? [String: Any] {
                let f = try XCTUnwrap(e.finishing, "\(context) finishing")
                XCTAssertEqual(f.points.count, (finishing["count"] as! NSNumber).intValue, "\(context) finishing")
                XCTAssertEqual(f.points[0].mono, P.int64(finishing["startMono"]), "\(context) finishing")
            } else { XCTAssertNil(e.finishing, "\(context) finishing") }
        }
    }

    func testLibrariesAsJava() throws {
        let json = try P.load()
        let texts = P.texts(json)
        for library in json["libraries"] as! [[String: Any]] {
            let name = library["name"] as! String
            let dir = P.temporaryFolder()
            defer { try? FileManager.default.removeItem(at: dir) }
            var sources: [String: String] = [:]
            for file in library["files"] as! [[String: Any]] {
                let text = (file["text"] as? String) ?? texts[(file["journal"] as! NSNumber).intValue]
                let url = dir.appendingPathComponent(file["name"] as! String)
                try Data(text.utf8).write(to: url)
                ChargeLibrary.setModified(url, P.int64(file["modified"]))
                XCTAssertEqual(ChargeLibrary.modified(url), P.int64(file["modified"]), "\(name): file times keep their milliseconds")
                sources[file["name"] as! String] = text
            }
            let store = try ChargeLibrary(directory: dir, rules: ChargeAutoRecordPolicy.keep, maxRecordings: (library["max"] as! NSNumber).intValue,
                                          budgetBytes: P.int64(library["budget"]))
            func listing() -> String { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().joined(separator: " ") }
            XCTAssertEqual(listing(), library["afterOpen"] as? String, "\(name): after open")
            for file in library["files"] as! [[String: Any]] {
                let saved = dir.appendingPathComponent((file["name"] as! String).replacingOccurrences(of: ".active", with: ".csv"))
                if FileManager.default.fileExists(atPath: saved.path) { ChargeLibrary.setModified(saved, P.int64(file["modified"])) }
            }
            if library["maintain"] as! Bool {
                XCTAssertEqual(try store.maintain(), (library["removed"] as! NSNumber).intValue, "\(name): removed")
                XCTAssertEqual(listing(), library["afterMaintain"] as? String, "\(name): after maintain")
                for facts in library["facts"] as! [[String: Any]] {
                    let file = facts["name"] as! String
                    let data = try Data(contentsOf: dir.appendingPathComponent(file))
                    XCTAssertEqual(ChargeGzip.compressed(data), facts["compressed"] as? Bool, "\(name) \(file): compressed")
                    XCTAssertEqual(ChargeGzip.comment(data) ?? "null", facts["expect"] as? String, "\(name) \(file): facts")
                    let plain = ChargeGzip.open(data)
                    XCTAssertEqual(plain?.count ?? 0, (facts["plainLength"] as! NSNumber).intValue, "\(name) \(file): plain length")
                    if let source = sources[file] { XCTAssertEqual(plain, Data(source.utf8), "\(name) \(file): the plain journal inside") }
                    XCTAssertEqual(P.sha256(data), facts["gzipSha256"] as? String, "\(name) \(file): the compressed file, byte for byte")
                }
                if let gzip = library["gzip"] as? String, let file = library["gzipName"] as? String {
                    let data = try XCTUnwrap(Data(base64Encoded: gzip))
                    XCTAssertEqual(ChargeGzip.open(data), Data(sources[file]!.utf8), "\(name): Java's compressed journal reads")
                    XCTAssertNotNil(Store.Facts.parse(ChargeGzip.comment(data)), "\(name): Java's facts parse")
                    XCTAssertEqual(ChargeLibrary.inspectJournal(data)?.profile, "p-synthetic-1")
                }
            }
            try checkSnapshot(store.snapshot(), library["snapshot"] as! [String: Any], name)
            var history: [String] = []
            for profile in ["p-synthetic-1", "p-synthetic-2", "bad profile"] {
                for h in try store.history(profile, full: 2) {
                    history.append([profile, h.id, h.charger.rawValue, P.javaName(h.stop), "\(h.startedWall)", "\(h.startedMono)", "\(h.points.count)",
                                    h.observedCompleteWall.map { "\($0)" } ?? "null", "\(h.pausedMs)", "\(h.pauses)", "\(h.chargerPausedMs)",
                                    "\(h.chargerPauses)", P.javaName(h.labelSource), P.bits(h.firstPercent), P.bits(h.lastPercent),
                                    "\(h.lastSampleMono)", "\(h.light)",
                                    h.points.isEmpty ? "" : ChargeJava.double(h.points.last!.batteryPercent) + "/" + ChargeJava.double(h.points[0].power)]
                        .joined(separator: "|"))
                }
            }
            let expectedHistory = (library["history"] as! [[String: Any]]).map { h -> String in
                [h["profile"], h["id"], h["charger"], h["stop"], "\(P.int64(h["startedWall"]))", "\(P.int64(h["startedMono"]))", "\(P.int64(h["points"]))",
                 h["observedCompleteWall"], "\(P.int64(h["pausedMs"]))", "\(P.int64(h["pauses"]))", "\(P.int64(h["chargerPausedMs"]))",
                 "\(P.int64(h["chargerPauses"]))", h["labelSource"], h["first"], h["last"], "\(P.int64(h["lastSampleMono"]))", "\(h["light"] as! Bool)",
                 h["expect"]].map { "\($0!)" }.joined(separator: "|")
            }
            XCTAssertEqual(history, expectedHistory, "\(name): history")
            let export = try store.exportJson("p-synthetic-1")
            XCTAssertEqual(export.count, (library["exportCount"] as! NSNumber).intValue, "\(name): export count")
            XCTAssertEqual(export.json.utf16.count, (library["exportLength"] as! NSNumber).intValue, "\(name): export length")
            XCTAssertEqual(String(export.json.prefix(1500)), library["exportStart"] as? String, "\(name): export start")
            XCTAssertEqual(P.sha256(Data(export.json.utf8)), library["exportSha256"] as? String, "\(name): export, byte for byte")
        }
    }

    private func checkSnapshot(_ snapshot: Store.Snapshot, _ expect: [String: Any], _ name: String) throws {
        XCTAssertEqual(snapshot.sessions, (expect["sessions"] as! NSNumber).intValue, "\(name): sessions")
        if expect["bytes"] != nil { XCTAssertEqual(snapshot.bytes, P.int64(expect["bytes"]), "\(name): bytes") }
        var qualified: [Int] = []
        for profile in ["p-synthetic-1", "p-synthetic-2"] { for charger in Store.Charger.allCases { qualified.append(snapshot.qualifiedRecordings(profile, charger)) } }
        XCTAssertEqual(qualified, (expect["qualified"] as! [NSNumber]).map { $0.intValue }, "\(name): qualified")
        let gauge = snapshot.gaugeCharge.keys.sorted().map { "\($0)|\(P.bits(snapshot.gaugeCharge[$0]!.ah))|\(P.bits(snapshot.gaugeCharge[$0]!.points))|\(snapshot.gaugeCharge[$0]!.sessions)" }
        XCTAssertEqual(gauge, (expect["gauge"] as! [[String: Any]]).map { "\($0["profile"]!)|\($0["ah"]!)|\($0["points"]!)|\(P.int64($0["sessions"]))" }, "\(name): gauge")
        let usable = snapshot.usableCapacity.keys.sorted().map { key -> String in
            let u = snapshot.usableCapacity[key]!
            return "\(key)|\(P.bits(u.ahPer100))|\(u.recordings)|\(u.provisional)"
        }
        XCTAssertEqual(usable, (expect["usable"] as! [[String: Any]]).map { "\($0["profile"]!)|\($0["ah"]!)|\(P.int64($0["recordings"]))|\($0["provisional"] as! Bool)" },
                       "\(name): usable capacity")
        let curves = expect["curves"] as! [[String: Any]]
        XCTAssertEqual(snapshot.curves.keys.sorted(), curves.map { $0["key"] as! String }, "\(name): curves")
        for c in curves {
            let key = c["key"] as! String
            guard let curve = snapshot.curves[key] else { continue }
            let summary = curve.summary()
            XCTAssertEqual(curve.qualifiedSessions, (c["qualified"] as! NSNumber).intValue, "\(name) \(key)")
            XCTAssertEqual("\(summary.jumpFrom)-\(summary.jumpTo)x\(summary.jumpRecordings)", c["jump"] as? String, "\(name) \(key): jump")
            XCTAssertEqual(summary.finishStarts.map { P.bits($0) }, c["finishStarts"] as? [String], "\(name) \(key): finish starts")
            XCTAssertEqual(String(summary.bins.map { $0.coverage.rawValue.first! }), c["expect"] as? String, "\(name) \(key): coverage")
            for (bin, e) in (c["bins"] as! [[Any]]).enumerated() {
                let b = summary.bins[bin]
                XCTAssertEqual(["\(b.sessions)", P.bits(b.minutes), P.bits(b.watts), "\(b.finishCovered)", "\(b.outsideTemperature)"],
                               ["\(P.int64(e[0]))", (e[1] as? String) ?? "null", (e[2] as? String) ?? "null", "\(e[3] as! Bool)", "\(e[4] as! Bool)"],
                               "\(name) \(key): bin \(bin)")
            }
            func duration(_ d: Store.Duration?) -> String {
                guard let d else { return "null" }
                return "\(P.bits(d.minutes))|\(d.sessions)|\(d.provisional)|\(d.single)|\(P.bits(d.joinedAt))"
            }
            func expected(_ value: Any) -> String {
                guard let d = value as? [Any] else { return "null" }
                return "\(d[0])|\(P.int64(d[1]))|\(d[2] as! Bool)|\(d[3] as! Bool)|\(d[4])"
            }
            for q in c["queries"] as! [[Any]] {
                let soc = Parity.double(q[0])!, x = Parity.double(q[1])!
                if q.count == 6 {
                    XCTAssertEqual([duration(curve.estimate(soc, x)), duration(curve.estimateProvisional(soc, x)), duration(curve.estimateJoined(soc, x, false)),
                                    duration(curve.estimateJoined(soc, x, true))], q[2...].map(expected), "\(name) \(key): estimates \(soc) to \(x)")
                } else {
                    XCTAssertEqual([duration(curve.estimateFinishing(soc, x)), duration(curve.estimateFinishing(soc, x, 52.5)), P.bits(curve.familyWatts(soc)),
                                    curve.powerMatch(soc, x).rawValue, curve.powerMatch(soc, x, true).rawValue, curve.familyPowerMatch(soc, x).rawValue],
                                   [expected(q[2]), expected(q[3]), (q[4] as? String) ?? "null", q[5] as! String, q[6] as! String, q[7] as! String],
                                   "\(name) \(key): finishing \(soc) at \(x) W")
                }
            }
        }
    }

    func testPolicyAsJava() throws {
        let json = try P.load()
        var checked = 0
        for c in json["policy"] as! [[String: Any]] {
            let expect = c["expect"] as! String
            let setting = P.charger(c["setting"]), detected = P.charger(c["detected"])
            switch c["kind"] as! String {
            case "label":
                let label = ChargeAutoRecordPolicy.label(setting, detected, Int(P.int64(c["stock"])), Int(P.int64(c["fast"])), baseline: c["baseline"] as! Bool)
                XCTAssertEqual("\(label.charger.rawValue)/\(label.source.rawValue)/\(P.javaName(label.setting))/\(ChargeAutoRecordPolicy.baseline(label))", expect)
            case "detectedLabel":
                XCTAssertEqual(P.javaName(ChargeAutoRecordPolicy.detectedLabel(setting, detected, P.charger(c["learned"]))), expect)
            case "relabel":
                let source = P.source(c["source"]), current = P.charger(c["current"])
                XCTAssertEqual("\(P.javaName(ChargeAutoRecordPolicy.relabel(source, current, detected)))/\(ChargeAutoRecordPolicy.countsAsCharger(source))/\(ChargeAutoRecordPolicy.choiceAllowed(current != nil, source))", expect)
            case "keep": XCTAssertEqual("\(ChargeAutoRecordPolicy.keep(P.int64(c["ran"]), Parity.double(c["gained"])!))", expect)
            case "movedAway":
                let age = P.int64(c["age"])
                XCTAssertEqual("\(ChargeAutoRecordPolicy.movedAway(c["connected"] as! Bool, Int(P.int64(c["speed"])), age < 0 ? 0 : 10_000, 10_000 + max(0, age)))", expect)
            case "chargeOffEnds":
                let automatic = c["automatic"] as! Bool, holds = c["holds"] as! Bool
                XCTAssertEqual("\(ChargeAutoRecordPolicy.chargeOffEnds(automatic, holds, P.int64(c["off"])))/\(ChargeAutoRecordPolicy.chargerOffWaitMs(automatic))/\(ChargeAutoRecordPolicy.holdsAfterHandStop(holds, automatic))", expect)
            case "holds":
                let stored = (c["isNull"] as! Bool) ? nil : c["stored"] as? String
                XCTAssertEqual(ChargeAutoRecordPolicy.store(ChargeAutoRecordPolicy.holds(stored)), expect)
            case "liveCharging":
                let state = Parity.double(c["state"])!, age = P.int64(c["age"])
                let live = ChargeAutoRecordPolicy.liveCharging(Store.Value(state, mono: P.MONO, source: 0x72), P.MONO + age)
                XCTAssertEqual("\(live.map { "\($0)" } ?? "null")/\(ChargeAutoRecordPolicy.clearsHold(age <= 5000, state, false))", expect)
            default: XCTFail("unknown policy case")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 200)
    }
}

final class ChargeRecordingRulesParityTests: XCTestCase {
    typealias Store = ChargeSessionStore
    typealias P = ChargeRecorderParity

    private func bool(_ value: Any?) -> Bool { value as! Bool }
    private func str(_ value: Any?) -> String? { value as? String }

    func testRecordingRulesAsJava() throws {
        let json = try P.load()
        let texts = P.texts(json)
        var checked = 0
        var curves: Store.Snapshot?
        for c in json["rules"] as! [[String: Any]] {
            let expect = c["expect"] as! String
            switch c["kind"] as! String {
            case "recovery":
                let policy = try XCTUnwrap(ChargeRecoveryPolicy(profile: "p", serial: "s", startedMono: P.MONO, disconnectSequence: 0))
                var result = ""
                for step in c["steps"] as! [[String: Any]] {
                    let now = P.int64(step["now"])
                    let r = policy.evaluate(now: now, selectedProfile: str(step["profile"]), savedSerial: str(step["serial"]),
                                            intentionalDisconnects: P.int64(step["sequence"]), permissions: bool(step["permissions"]),
                                            bluetoothOn: bool(step["bluetooth"]), connected: bool(step["connected"]), ready: bool(step["ready"]),
                                            recoverable: bool(step["recoverable"]), transportSerial: str(step["transport"]),
                                            frame: (step["frame"] as? [String: Any]).map(P.frame))
                    result += "\(P.javaName(r.stop))/\(r.record)/\(r.beganRecovery)/\(r.resumed)/\(policy.recovering)/\(policy.remainingMs(now + 1000)) "
                }
                XCTAssertEqual(result, expect, "recovery")
            case "recoveryBad":
                let made = ChargeRecoveryPolicy(profile: bool(c["profileNull"]) ? nil : str(c["profile"]), serial: bool(c["serialNull"]) ? nil : str(c["serial"]),
                                                startedMono: P.MONO, disconnectSequence: 0)
                XCTAssertEqual(made == nil ? "throws" : "ok", expect)
            case "invite":
                let stored: [Any?] = [nil, "dismissed", "sent", "later", true, "SENT"]
                XCTAssertEqual("\(ChargeInvite.shows(bool(c["chosen"]), stored[Int(P.int64(c["stored"]))]))", expect)
            case "handOver":
                var h = ChargeInvite.HandOver()
                var r = ""
                for step in (c["steps"] as! String).components(separatedBy: " ") {
                    switch step {
                    case "opened": h.opened()
                    case "paused": h.paused()
                    case "resumed": h.resumed()
                    default: r += "\(h.stopped(interactive: step != "stopped-", changing: step == "stoppedc"))"
                    }
                    r += "\(h.pending) "
                }
                XCTAssertEqual(r, expect, "hand-over \(c["steps"]!)")
            case "tip":
                let maps: [[String: Any]?] = [nil, [:], ["estimate_tip_hidden_no_recordings": true],
                                              ["estimate_tip_hidden_other_charger": true, "estimate_tip_hidden_no_recordings": "true"]]
                let map = maps[Int(P.int64(c["map"]))], shown = bool(c["shown"]), recording = bool(c["recording"]), other = bool(c["other"])
                let saved: Bool? = str(c["saved"]) == "null" ? nil : str(c["saved"]) == "true"
                let tip = ChargeEstimateTip.choose(shown, saved, recording, otherCharger: other, map)
                let charger = ChargeEstimateTip.withCharger(ChargeEstimateTip.choose(shown, saved, recording, map), shown, other, map)
                let keepOn = ChargeEstimateTip.withKeepOn(tip, shown, recording)
                XCTAssertEqual("\(tip?.javaName ?? "null")/\(charger?.javaName ?? "null")/\(keepOn?.javaName ?? "null")/"
                               + (tip.map { ChargeEstimateTip.icon($0) + ":" + $0.hiddenKey } ?? ""), expect)
            case "saved":
                let r = ChargeEstimateTip.savedFromSnapshot(Int(P.int64(c["sessions"])), bool(c["evidence"]))
                XCTAssertEqual(r.map { "\($0)" } ?? "null", expect)
            case "farOff":
                XCTAssertEqual("\(RecordChargerHint.farOff(Parity.double(c["saved"])!, Parity.double(c["live"])!))", expect)
            case "hintShow":
                let charger = P.charger(c["charger"]), way = Int(P.int64(c["way"])), source = P.source(c["source"])
                let recording = bool(c["recording"]), slowed = bool(c["slowed"])
                XCTAssertEqual("\(P.javaName(RecordChargerHint.otherFamily(charger, way)))/\(RecordChargerHint.show(true, true, recording, source, charger, slowed, true))/"
                               + "\(RecordChargerHint.show(true, way != 0, recording, slowed, true))/\(RecordChargerHint.fileable(source, charger))", expect)
            case "hint":
                if curves == nil {
                    let dir = P.temporaryFolder()
                    defer { try? FileManager.default.removeItem(at: dir) }
                    for i in (c["journals"] as! String).components(separatedBy: " ").map({ Int($0)! }) {
                        let url = dir.appendingPathComponent(String(format: "%08x-0000-4000-8000-000000000000.csv", i + 1))
                        try Data(texts[i].utf8).write(to: url)
                        ChargeLibrary.setModified(url, P.WALL + Int64(i))
                    }
                    curves = try ChargeLibrary(directory: dir).snapshot()
                }
                let set = c["curves"] as! String
                let stock = set == "fast" ? nil : curves!.curves[Store.key("p-synthetic-1", .stock)]
                let fast = set == "stock" ? nil : curves!.curves[Store.key("p-synthetic-1", .highSpeed)]
                let hint = RecordChargerHint()
                let variant = Int(P.int64(c["variant"]))
                var r = ""
                for (k, step) in (c["steps"] as! [[Any]]).enumerated() {
                    if variant == 4 && k == 18 { hint.disconnected(); r += "d " }
                    let now = P.int64(step[6])
                    hint.observe(profile: step[0] as? String, charging: step[1] as! Bool, soc: Parity.double(step[2]), volts: Parity.double(step[3]),
                                 amps: Parity.double(step[4]), frameMs: P.int64(step[5]), nowMs: now, stock: stock, fast: fast)
                    r += "\(hint.sustained("p-synthetic-1", now)):\(P.javaName(hint.otherFamily("p-synthetic-1", now))) "
                }
                XCTAssertEqual(r, expect, "hint \(set) \(variant)")
            case "hintReset":
                let hint = RecordChargerHint()
                hint.observe(profile: "p-synthetic-1", charging: true, soc: 60, volts: 51.2, amps: -6.5, frameMs: P.MONO, nowMs: P.MONO, stock: nil, fast: nil)
                XCTAssertEqual("\(hint.sustained("p-synthetic-1", P.MONO + 15000))/\(P.javaName(hint.otherFamily("p-synthetic-1", P.MONO + 15000)))", expect)
            default: XCTFail("unknown rule case \(c["kind"]!)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 250)
    }
}
