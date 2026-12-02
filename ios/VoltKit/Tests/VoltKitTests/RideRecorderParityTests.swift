// Replays ios/Parity/rides-recorder-v1.json (tests/ParityExportRideRecorder.java): the ride journal's format and the ride
// store on disk. Every script runs through RideLibrary in a temporary folder and must leave Java's exact bytes; every
// journal Java wrote must read back into Java's summary. All values here come from + - * / and comparisons, so every
// double is compared bit for bit.
import Foundation
import XCTest
@testable import VoltKit

enum RecorderParity {
    static var cached: [String: Any]?
    static func json() throws -> [String: Any] {
        if let cached { return cached }
        let loaded = try Parity.load("rides-recorder-v1.json")
        cached = loaded
        return loaded
    }
    static func double(_ value: Any?) -> Double? { value is NSNull ? nil : Parity.double(value) }
    static func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return x.isNaN && y.isNaN || x.bitPattern == y.bitPattern
        default: return false
        }
    }
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("volt-recorder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// Ride ids in order: 00000000-0000-4000-8000-000000000001, ...
    static func ids() -> () -> String {
        var next = 0
        return { next += 1; return String(format: "00000000-0000-4000-8000-%012d", next) }
    }

    /// The fields of a summary that differ from Java's (RideStore.Summary.fields plus the flags the exporter adds).
    static func mismatches(_ s: RideStore.Summary, _ expect: [String: Any]) -> [String] {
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
        var wrong: [String] = []
        for (key, value) in expect {
            if let mine = doubles[key] { if !same(mine, double(value)) { wrong.append(key) } }
            else if let mine = longs[key] { if mine != (value as? NSNumber)?.int64Value { wrong.append(key) } }
            else if let mine = flags[key] { if mine != value as? Bool { wrong.append(key) } }
            else if let mine = strings[key] { if mine != value as? String { wrong.append(key) } }
            else { wrong.append("unknown field " + key) }
        }
        return wrong
    }
}

final class RideRecorderParityTests: XCTestCase {
    func testDoublesAreWrittenAsJavaWritesThem() throws {
        let cases = try RecorderParity.json()["doubles"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 15_000)
        for c in cases {
            let value = RecorderParity.double(c["value"])!, expect = c["expect"] as! String
            XCTAssertEqual(RideJournal.javaDouble(value), expect, "\(value.bitPattern)")
            XCTAssertTrue(RecorderParity.same(RideJournal.javaParseDouble(expect), value), expect)
        }
        for c in try RecorderParity.json()["parses"] as! [[String: Any]] {
            let text = c["text"] as! String
            XCTAssertTrue(RecorderParity.same(RideJournal.javaParseDouble(text), RecorderParity.double(c["expect"])), "parse \(text.debugDescription)")
        }
    }

    func testUtcStampMatchesJava() throws {
        for c in try RecorderParity.json()["utc"] as! [[String: Any]] {
            XCTAssertEqual(RideJournal.utc((c["wall"] as! NSNumber).int64Value), c["expect"] as? String)
        }
    }

    func testCsvMatchesJava() throws {
        let json = try RecorderParity.json()
        for c in json["csvRows"] as! [[String: Any]] {
            let values = (c["values"] as! [Any]).map { $0 as? String }
            XCTAssertEqual(RideJournal.csvRow(values), c["expect"] as? String)
        }
        for c in json["csvRecords"] as! [[String: Any]] {
            let text = c["text"] as! String
            XCTAssertEqual(try RideJournal.records(text), c["expect"] as! [[String]], text.debugDescription)
        }
        XCTAssertThrowsError(try RideJournal.records(String(repeating: "x", count: 70_000) + "\n"))
    }

    /// Every script through RideLibrary: the same journal bytes, stop outcomes, summaries and list order as Java's.
    func testScriptsWriteJavasBytes() throws {
        var learnedChecked = 0
        defer { XCTAssertGreaterThan(learnedChecked, 8) }
        for script in try RecorderParity.json()["scripts"] as! [[String: Any]] {
            let name = script["name"] as! String
            let root = try RecorderParity.temporaryFolder()
            defer { try? FileManager.default.removeItem(at: root) }
            let ridesFolder = root.appendingPathComponent("rides"), held = root.appendingPathComponent("held")
            let makeId = RecorderParity.ids()
            var library = try RideLibrary(directory: ridesFolder, heldDirectory: held, makeId: makeId)
            var ids: [String] = []
            for op in script["ops"] as! [[Any]] {
                func long(_ i: Int) -> Int64 { (op[i] as! NSNumber).int64Value }
                func expect() -> Any? { (op.last as? [String: Any])?["expect"] }
                switch op[0] as! String {
                case "direction": try library.setCurrentDirection(RideStore.CurrentDirection(journal: op[1] as! String))
                case "start":
                    ids.append(try library.start(scooterId: op[1] as! String, label: op[2] as! String, wallMs: long(3), monoMs: long(4),
                                                 timeZone: op[5] as? String))
                case "sample":
                    let readings: [(key: String, reading: RideJournal.Reading?)] = (op[3] as! [[Any]]).map { r in
                        (r[0] as! String, RideJournal.Reading(number: RecorderParity.double(r[1]), text: r[2] as? String, unit: r[3] as? String,
                                                              sourceCmd: (r[4] as! NSNumber).intValue, updatedMonoMs: (r[5] as! NSNumber).int64Value))
                    }
                    try library.sample(wallMs: long(1), monoMs: long(2), readings: readings)
                case "gap": try library.markGap(wallMs: long(1), monoMs: long(2), reason: op[3] as! String)
                case "switchedOff": library.markGapSwitchedOff()
                case "heartbeat": try library.heartbeat(wallMs: long(1), monoMs: long(2))
                case "note": try library.setNotes(op[1] as? String)
                case "charge": try library.markChargeExemption(op[1] as? String)
                case "rename":
                    let outcome: String
                    do { try library.rename(id: ids[Int(long(1))], name: op[2] as? String); outcome = "ok" } catch { outcome = "refused" }
                    XCTAssertEqual(outcome, op[3] as? String, "\(name): rename")
                case "stop":
                    let index = library.activeId.flatMap { ids.firstIndex(of: $0) } ?? -1
                    let km = RecorderParity.double(op[5]), answer = op[6] as? Bool
                    let summary = try library.stop(wallMs: long(1), monoMs: long(2), reason: op[3] as! String, discardShort: op[4] as! Bool,
                                                   phoneKm: km.map { value in { value } }, discarding: answer.map { a in { _ in a } })
                    let e = expect() as! [String: Any]
                    XCTAssertEqual(index, (e["ride"] as! NSNumber).intValue, "\(name): stopped ride")
                    XCTAssertEqual(library.lastStopDiscarded, e["discarded"] as? Bool, "\(name): ride \(index) discarded")
                    XCTAssertEqual(library.lastStopWallMs, (e["lastStopWallMs"] as! NSNumber).int64Value, "\(name): lastStopWallMs")
                    XCTAssertEqual(library.lastStopAutomatic, e["lastStopAutomatic"] as? Bool, "\(name): lastStopAutomatic")
                    XCTAssertEqual(RecorderParity.mismatches(summary!, e["summary"] as! [String: Any]), [], "\(name): stop summary of ride \(index)")
                case "restore": XCTAssertEqual(library.restoreHeld(ids[Int(long(1))]), expect() as? Bool, "\(name): restore")
                case "purge":
                    let removed = RideHold(root: held).purge(nowWallMs: long(1)).map { ids.firstIndex(of: $0)! }
                    XCTAssertEqual(removed, expect() as? [Int], "\(name): purge")
                case "delete": XCTAssertEqual(try library.delete(ids[Int(long(1))]), expect() as? Bool, "\(name): delete")
                case "crash":
                    let journal = try library.journal(ids[Int(long(1))])
                    let handle = try FileHandle(forWritingTo: journal)
                    try handle.seekToEnd(); try handle.write(contentsOf: Data((op[2] as! String).utf8)); try handle.close()
                    library = try RideLibrary(directory: ridesFolder, heldDirectory: held, makeId: makeId)
                default: XCTFail("\(name): unknown op \(op[0])")
                }
            }
            for (index, ride) in (script["rides"] as! [[String: Any]]).enumerated() {
                let id = ids[index], url = try library.journal(id)
                if let text = ride["journal"] as? String {
                    let written = try Data(contentsOf: url)
                    XCTAssertEqual(written, Data(text.utf8), "\(name): ride \(index) journal bytes")
                    if written != Data(text.utf8) { firstDifference(String(decoding: written, as: UTF8.self), text, "\(name) ride \(index)") }
                    let summary = try XCTUnwrap(library.get(id))
                    XCTAssertEqual(RecorderParity.mismatches(summary, ride["expect"] as! [String: Any]), [], "\(name): ride \(index) summary")
                } else {
                    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "\(name): ride \(index) should be gone")
                }
                let heldJournal = held.appendingPathComponent(id).appendingPathComponent(id + ".csv")
                XCTAssertEqual(FileManager.default.fileExists(atPath: heldJournal.path), ride["held"] as? Bool, "\(name): ride \(index) held")
            }
            XCTAssertEqual(try library.list().map { ids.firstIndex(of: $0.id)! }, script["list"] as! [Int], "\(name): list order")
            XCTAssertEqual(library.activeId.flatMap { ids.firstIndex(of: $0) } ?? -1, script["active"] as? Int, "\(name): active")
            if let learned = script["learned"] as? [String: Any] {
                let r = try library.learnedRange(profile: learned["profile"] as! String, now: 1_766_000_000_000)
                let e = learned["expect"] as! [Any]
                XCTAssertEqual([r.status.rawValue, r.model.rawValue], [e[0] as! String, e[1] as! String], "\(name): learned status")
                XCTAssertEqual([r.rides, r.rejectedRides, r.unreadableRides, r.energyRides, r.gaugePoints], e[2...6].map { ($0 as! NSNumber).intValue },
                               "\(name): learned counts")
                XCTAssertTrue(RecorderParity.same(r.distanceKm, RecorderParity.double(e[7])) && RecorderParity.same(r.fullRangeKm, RecorderParity.double(e[8]))
                              && RecorderParity.same(r.whPerKm, RecorderParity.double(e[9])), "\(name): learned numbers")
                learnedChecked += 1
            }
        }
    }

    /// The other direction: every journal Java wrote, read on the iPhone, gives Java's summary.
    func testJavaJournalsReadIntoJavasSummaries() throws {
        let json = try RecorderParity.json()
        var read = 0
        for script in json["scripts"] as! [[String: Any]] {
            for ride in script["rides"] as! [[String: Any]] {
                guard let text = ride["journal"] as? String else { continue }
                let summary = try XCTUnwrap(RideJournal.replay(text, id: "java").map { RideStore.Summary($0) })
                XCTAssertEqual(RecorderParity.mismatches(summary, ride["expect"] as! [String: Any]), [], script["name"] as! String)
                read += 1
            }
        }
        for c in json["reads"] as! [[String: Any]] {
            let expect = c["expect"] as! [String: Any], name = c["name"] as! String
            let summary = try RideJournal.replay(c["journal"] as! String, id: "java").map { RideStore.Summary($0) }
            if expect.isEmpty { XCTAssertNil(summary, name) } else {
                XCTAssertEqual(RecorderParity.mismatches(try XCTUnwrap(summary, name), expect), [], name)
            }
            read += 1
        }
        XCTAssertGreaterThan(read, 30)
    }

    /// Opening a folder with an unfinished journal recovers it as Java's RideStore does: the same bytes after.
    func testRecoveryLeavesJavasBytes() throws {
        for c in try RecorderParity.json()["repairs"] as! [[String: Any]] {
            let name = c["name"] as! String
            let folder = try RecorderParity.temporaryFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let id = "1f1e1d1c-1b1a-4918-9716-151413121110"
            let url = folder.appendingPathComponent(id + ".csv")
            try Data((c["journal"] as! String).utf8).write(to: url)
            let library = try RideLibrary(directory: folder)
            XCTAssertEqual(String(decoding: try Data(contentsOf: url), as: UTF8.self), c["expect"] as? String, name)
            XCTAssertEqual(library.activeId == id, c["active"] as? Bool, name)
        }
    }

    /// Auto-record's gate and holds (AutoStartPolicy): every step of Java's sequences, and the static rules.
    func testAutoStartPolicyMatchesJava() throws {
        let json = try RecorderParity.json()["autoStart"] as! [String: Any]
        final class Transport {}
        var steps = 0
        for sequence in json["sequences"] as! [[[Any]]] {
            let policy = AutoStartPolicy()
            let controllers = [Transport(), Transport()]
            for step in sequence {
                func long(_ i: Int) -> Int64 { (step[i] as! NSNumber).int64Value }
                switch step[0] as! String {
                case "link":
                    policy.observeLink(connected: step[1] as! Bool, generation: Int(long(2)), nowMs: long(3), switchedOff: step[4] as! Bool,
                                       controller: controllers[Int(long(5))], riderDisconnects: long(6), ownPause: step[7] as! Bool)
                case "speed": policy.observeSpeed(connected: step[1] as! Bool, speedRaw: Int(long(2)), sampleMs: long(3), nowMs: long(4))
                case "riderStoppedRecording": policy.riderStoppedRecording()
                case "recordingStartFailed": policy.recordingStartFailed()
                case "riderLeftRidingMode": policy.riderLeftRidingMode()
                case "rideModeOpened": policy.rideModeOpened()
                default: XCTFail("unknown step \(step[0])")
                }
                let expect = (step.last as! [String: Any])["expect"] as! [Bool]
                XCTAssertEqual([policy.recordHeld, policy.rideModeHeld,
                                policy.shouldRecord(enabled: true, moving: true, recording: false, chargeRecording: false, simulating: false,
                                                    phoneSaving: false, canStart: true),
                                policy.shouldOpenRidingMode(enabled: true, moving: true, screenClear: true)], expect, "step \(steps)")
                steps += 1
            }
        }
        XCTAssertEqual(steps, 6000)
        for c in json["moving"] as! [[Any]] {
            XCTAssertEqual(AutoStartPolicy.moving(connected: c[0] as! Bool, speedRaw: (c[1] as! NSNumber).intValue,
                                                  sampleMs: (c[2] as! NSNumber).int64Value, nowMs: (c[3] as! NSNumber).int64Value),
                           (c[4] as! [String: Any])["expect"] as? Bool)
        }
        for c in json["rules"] as! [[Any]] {
            let bits = (c[0] as! NSNumber).intValue
            let b = (0..<7).map { bits >> $0 & 1 == 1 }
            let mine = [AutoStartPolicy.recordsNow(autoRecord: b[0], backgroundAllowed: b[1], onScreen: b[2]),
                        AutoStartPolicy.backgroundSwitchDrawnOn(autoRecord: b[0], backgroundAllowed: b[1]),
                        AutoStartPolicy.asksLocationFirst(phoneGps: b[0], simulating: b[1], riding: b[2]),
                        AutoStartPolicy.asksLocationOnGpsOn(autoRecord: b[0], simulating: b[1], riding: b[2]),
                        AutoStartPolicy.offersLocationOnScreen(autoRecord: b[0], phoneGps: b[1], hasLocation: b[2], declined: b[3],
                                                               simulating: b[4], riding: b[5], screenClear: b[6]),
                        AutoStartPolicy.declineNote(b[0], answered: b[1], hasLocation: b[2]),
                        AutoStartPolicy.screenClear(resumed: b[0], windowFocused: b[1], ridingOpen: b[2], onboarding: b[3],
                                                    inSetupOrEditor: b[4], textEntry: b[5])]
            XCTAssertEqual(mine, (c[1] as! [String: Any])["expect"] as! [Bool], "rules \(bits)")
        }
    }

    /// Reading a file one record at a time (1 MiB pieces) gives what reading its whole text gives, across piece edges with
    /// multi-byte characters and quoted line feeds; and the open-time tail check finds each finished Java journal's STOP.
    func testStreamingReadMatchesWholeTextRead() throws {
        let folder = try RecorderParity.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var big = ""
        var found = 0
        defer { XCTAssertGreaterThan(found, 20) }
        for script in try RecorderParity.json()["scripts"] as! [[String: Any]] {
            for ride in script["rides"] as! [[String: Any]] {
                guard let text = ride["journal"] as? String else { continue }
                let url = folder.appendingPathComponent("j.csv")
                try Data(text.utf8).write(to: url)
                let whole = try XCTUnwrap(RideJournal.replay(text, id: "x")), streamed = try XCTUnwrap(RideJournal.replay(file: url, id: "x"))
                XCTAssertEqual(RecorderParity.mismatches(RideStore.Summary(streamed), ride["expect"] as! [String: Any]), [])
                XCTAssertEqual(whole.points, streamed.points)
                // The tail check never calls an unfinished journal finished, and finds the plain finished ones.
                if let stop = RideJournal.finishedStop(url) { XCTAssertTrue(whole.stopped); XCTAssertEqual(stop[14], whole.stopReason); found += 1 }
                else { XCTAssertTrue(!whole.stopped || String(text.suffix(16384)).contains("\"") || text.contains("\r"), script["name"] as! String) }
                if big.isEmpty { big = text }
            }
        }
        // Over 3 MiB with a note (quoted line feed, emoji) placed across the piece edges.
        var text = big
        let note = RideJournal.row("NOTE", 1, 1, details: "edge \u{1F6F4}\nline, \"two\" é")
        while text.utf8.count < 3 * (1 << 20) { text += note + RideJournal.row("HEARTBEAT", 1, 1) }
        let url = folder.appendingPathComponent("big.csv")
        try Data(text.utf8).write(to: url)
        var streamed: [[String]] = []
        try RideJournal.forEachRecord(in: url) { streamed.append($0) }
        XCTAssertEqual(streamed, try RideJournal.records(text))
        // A torn tail without its line feed is dropped either way.
        try Data((text + "1,NOTE,torn").utf8).write(to: url)
        var count = 0
        try RideJournal.forEachRecord(in: url) { _ in count += 1 }
        XCTAssertEqual(count, streamed.count)
    }

    private func firstDifference(_ mine: String, _ java: String, _ name: String) {
        let a = mine.components(separatedBy: "\n"), b = java.components(separatedBy: "\n")
        for i in 0..<max(a.count, b.count) where (i < a.count ? a[i] : "") != (i < b.count ? b[i] : "") {
            print("\(name) line \(i + 1):\n  swift: \(i < a.count ? a[i] : "")\n  java:  \(i < b.count ? b[i] : "")")
            return
        }
    }
}
