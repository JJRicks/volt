// Replays Export ride data's golden cases (ios/Parity/ride-export-v1.json, written from Volt's Java by
// tests/ParityExportRideExport.java): every file RideExportFiles offers, for 59 fixture rides and rides with a phone
// recording, byte for byte; which formats each ride offers and why not; names; the remembered choice; StrictMath.
// A file that differs prints where: its first differing byte, with Java's and Swift's text around it.
import Foundation
import XCTest
@testable import VoltKit

final class RideExportParityTests: XCTestCase {
    private static var cached: [String: Any]?
    private func json() throws -> [String: Any] {
        if let cached = Self.cached { return cached }
        let loaded = try Parity.load("ride-export-v1.json")
        Self.cached = loaded
        return loaded
    }
    private var zone: TimeZone { TimeZone(identifier: (try? json()["zone"] as? String) ?? "America/Denver")! }
    private func optional(_ value: Any?) -> String? { value is NSNull ? nil : value as? String }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("volt-export-parity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Where two byte strings first differ, with some text around it from each.
    static func firstDifference(_ expected: [UInt8], _ actual: [UInt8]) -> String {
        let n = min(expected.count, actual.count)
        var i = 0
        while i < n && expected[i] == actual[i] { i += 1 }
        func around(_ b: [UInt8]) -> String {
            let from = max(0, i - 60), to = min(b.count, i + 60)
            return String(decoding: b[from..<to], as: UTF8.self)
        }
        return "lengths \(expected.count) / \(actual.count); first difference at byte \(i)\n  Java:  …\(around(expected))…\n  Swift: …\(around(actual))…"
    }

    func testEveryFileMatchesJavaByteForByte() throws {
        let appVersion = try json()["appVersion"] as? String
        var counts: [String: Int] = [:], missing = 0
        for ride in try json()["rides"] as! [[String: Any]] {
            let name = ride["name"] as! String, id = ride["id"] as! String
            let dir = try folder()
            var journalURL: URL?, phoneURL: URL?, motionURL: URL?
            if let journal = optional(ride["journal"]) {
                journalURL = dir.appendingPathComponent(id + ".csv"); try Data(journal.utf8).write(to: journalURL!)
            }
            if let phone = optional(ride["phone"]) {
                phoneURL = dir.appendingPathComponent(id + "-phone.csv"); try Data(phone.utf8).write(to: phoneURL!)
            }
            if let motion = optional(ride["motionFile"]) {
                motionURL = dir.appendingPathComponent(id + "-motion.csv"); try Data(motion.utf8).write(to: motionURL!)
            }
            let summary: RideStore.Summary? = try journalURL.flatMap { try RideJournal.replay(file: $0, id: id) }.map { RideStore.Summary($0) }
            XCTAssertEqual(summary.map(RideExportText.summaryJson), optional(ride["summaryJson"]), "\(name): Summary.toJson")
            var track: PhoneTrack?, unreadable = false
            if phoneURL != nil || motionURL != nil {
                do { track = try PhoneTrack.load(id: id, raw: phoneURL ?? dir.appendingPathComponent(id + "-phone.csv")) } catch { unreadable = true }
            }
            let phone: RideExportFiles.Phone? = phoneURL == nil && motionURL == nil ? nil
                : RideExportFiles.Phone(saving: false, journal: phoneURL != nil, motion: motionURL != nil, track: track, unreadable: unreadable)
            let stem = RideExportFiles.stem(id, summary, zone: zone)
            XCTAssertEqual(stem, ride["stem"] as? String, name)
            XCTAssertEqual(phone?.recorded ?? false, ride["recorded"] as? Bool, name)
            XCTAssertEqual(RideExportFiles.listed(phone).map(\.id), ride["listed"] as? [String], name)
            let files = ride["files"] as! [String: [String: Any]]
            let sources = RideExportFiles.Sources(journal: journalURL, phoneRaw: phoneURL, motion: motionURL)
            for format in RideExportFiles.Format.allCases {
                let e = try XCTUnwrap(files[format.id], "\(name) \(format.id)")
                let at = "\(name) · \(format.id)"
                XCTAssertEqual(RideExportFiles.why(format, phone).rawValue, e["why"] as? String, at)
                XCTAssertEqual(RideExportFiles.fileName(format, stem), e["name"] as? String, at)
                XCTAssertEqual(RideExportFiles.shownName(format, stem), e["shown"] as? String, at)
                let output = dir.appendingPathComponent("out-" + format.id)
                do {
                    try RideExportFiles.write(format, rideId: id, summary: summary, sources: sources, track: track, appVersion: appVersion,
                                              zone: zone, to: output)
                    // A file Java made as one of its sources' bytes names that source.
                    let copyOf = (e["copyOf"] as? String).flatMap { optional(ride[$0]) }
                    guard let text = (e["text"] as? String) ?? copyOf else { XCTFail("\(at): Java gave none (\(e))"); continue }
                    let expected = [UInt8](text.utf8), actual = [UInt8](try Data(contentsOf: output))
                    if expected != actual { XCTFail("\(at): \(Self.firstDifference(expected, actual))") }
                    XCTAssertEqual(Int64(actual.count), (e["length"] as? NSNumber)?.int64Value, at)
                    counts[format.id, default: 0] += 1
                } catch is RideExportFiles.Missing {
                    XCTAssertEqual(e["missing"] as? Bool, true, "\(at): Swift says missing")
                    missing += 1
                } catch {
                    XCTAssertNotNil(e["failed"], "\(at): Swift failed with \(error)")
                }
            }
        }
        print("RideExportParityTests: files equal by format \(counts.sorted { $0.key < $1.key }), missing as Java \(missing)")
    }

    /// The full chart's power line (RidesScreen.java:1379): every kept point of RideStore.fullTrend, regen inferred over
    /// the whole ride on an unsigned one, each value's bits Java's.
    func testTheFullChartsPowerLineMatchesJava() throws {
        var rides = 0, points = 0, inferred = 0
        for ride in try json()["rides"] as! [[String: Any]] {
            guard let full = ride["fullChart"] as? [String: Any], let journal = optional(ride["journal"]) else { continue }
            let name = ride["name"] as! String, id = ride["id"] as! String
            let url = try folder().appendingPathComponent(id + ".csv")
            try Data(journal.utf8).write(to: url)
            let time = try XCTUnwrap(RideFileTime.of(url))
            if full["unavailable"] as? Bool == true {
                XCTAssertThrowsError(try RideLibrary.fullTrend((url, time.length, time.modified), id: id), name)
                continue
            }
            let trend = try RideLibrary.fullTrend((url, time.length, time.modified), id: id)
            XCTAssertEqual(trend.count, (full["points"] as! NSNumber).intValue, name)
            let summary = try XCTUnwrap(try RideJournal.replay(file: url, id: id).map { RideStore.Summary($0) })
            let power = RideChartData.build(trend, miles: false, inferRegen: summary.unsignedCurrent)[0]
            XCTAssertEqual(power.directionInferred, full["inferred"] as? Bool, name)
            let expected = full["power"] as! [[Any]]
            XCTAssertEqual(power.values.count, expected.count, name)
            for (v, e) in zip(power.values, expected) {
                let bits = (e[1] as? String).map { UInt64($0, radix: 16)! }
                guard v.time == (e[0] as! NSNumber).int64Value, v.value?.bitPattern == bits, v.segment == (e[2] as! NSNumber).intValue else {
                    XCTFail("\(name): at \(v.time) Swift \(String(describing: v.value)), Java \(e)"); break
                }
            }
            rides += 1; points += trend.count; inferred += power.directionInferred ? 1 : 0
        }
        print("RideExportParityTests: full chart power equal for \(rides) rides, \(points) points, \(inferred) with inferred regen")
        XCTAssertGreaterThan(rides, 50)
    }

    func testAvailabilityChoicesAndNamesMatchJava() throws {
        func fake(fixes: Bool, motion: Bool) -> PhoneTrack {
            let point = PhoneTrack.Point(monoMs: 1000, wallMs: 1000, elapsedMs: 1000, latitude: 0.5, longitude: -150, accuracyM: 3, segment: 1,
                                         gapBefore: true, speedMps: nil, speedAccuracyMps: nil, altitudeM: nil, verticalAccuracyM: nil,
                                         relativeAltitudeM: nil, gradePercent: nil, gpsAccelerationMps2: nil, scooterAccelerationMps2: nil,
                                         powerW: nil, batteryPercent: nil, scooterSpeedKmh: nil, elevationSource: "", distanceSoFarMeters: 0)
            return PhoneTrack(id: "fake", placement: nil, points: fixes ? [point] : [], rejected: 0, rejectedElevation: 0,
                              motionCount: motion ? 4 : 0, distance: nil, ascent: nil, descent: nil)
        }
        for state in try json()["states"] as! [[String: Any]] {
            let t = Int((state["track"] as! NSNumber).intValue), m = state["motionSamples"] as! Bool
            let phone = RideExportFiles.Phone(saving: state["saving"] as! Bool, journal: state["journal"] as! Bool, motion: state["motion"] as! Bool,
                                              track: t >= 2 ? fake(fixes: t == 3, motion: m) : nil, unreadable: t == 1)
            XCTAssertEqual(phone.recorded, state["recorded"] as? Bool, "\(state)")
            XCTAssertEqual(RideExportFiles.Format.allCases.map { RideExportFiles.why($0, phone).rawValue }, state["why"] as? [String], "\(state)")
            XCTAssertEqual(RideExportFiles.listed(phone).map(\.id), state["listed"] as? [String], "\(state)")
        }
        let withFixes = RideExportFiles.Phone(saving: false, journal: true, motion: true, track: fake(fixes: true, motion: true), unreadable: false)
        let noFixes = RideExportFiles.Phone(saving: false, journal: true, motion: false, track: fake(fixes: false, motion: true), unreadable: false)
        for c in try json()["choices"] as! [[String: Any]] {
            let stored = optional(c["stored"]), everything = c["everything"] as! Bool
            let parsed = RideExportFiles.parse(stored, everything: everything)
            let order = RideExportFiles.Format.allCases
            XCTAssertEqual(order.filter { parsed.contains($0) }.map(\.id), c["parsed"] as? [String], "\(String(describing: stored))")
            XCTAssertEqual(RideExportFiles.format(parsed, everything: everything), c["formatted"] as? String)
            guard everything else { continue }
            let phones: [RideExportFiles.Phone?] = [nil, withFixes, noFixes]
            XCTAssertEqual(phones.map { p in order.filter { RideExportFiles.initial(parsed, p).contains($0) }.map(\.id) }, c["initial"] as? [[String]])
            let checked: Set<RideExportFiles.Format> = [.SENSOR_CSV, .GPX]
            XCTAssertEqual(phones.map { RideExportFiles.format(RideExportFiles.remember(parsed, $0, checked)) }, c["remember"] as? [String])
        }
        for s in try json()["stems"] as! [[Any]] {
            XCTAssertEqual(RideExportFiles.stem(s[2] as! String, (s[1] as! NSNumber).int64Value, TimeZone(identifier: s[0] as! String)!), s[3] as? String)
        }
        for v in try json()["values"] as! [[Any]] {
            XCTAssertEqual(RideExportText.value(v[0] as! String), v[1] as? String)
            XCTAssertEqual(RideExportText.isNumber(v[0] as! String), v[2] as? Bool)
        }
        for f in try json()["formats"] as! [[Any]] {
            let format = try XCTUnwrap(RideExportFiles.Format(rawValue: f[0] as! String))
            XCTAssertEqual([format.id, format.suffix, format.mime], [f[1] as! String, f[2] as! String, f[3] as! String])
            XCTAssertEqual(format.phone, f[4] as? Bool); XCTAssertEqual(format.section, (f[5] as! NSNumber).intValue)
        }
    }

    /// Java's StrictMath (FdLibm) on PhoneRideStore's kind of inputs, bit for bit.
    func testStrictMathMatchesJava() throws {
        func d(_ v: Any) -> Double { Double(bitPattern: UInt64(v as! String, radix: 16)!) }
        let cases = try json()["math"] as! [[Any]]
        for c in cases {
            XCTAssertEqual(PhoneTrack.distanceMeters(d(c[0]), d(c[1]), d(c[2]), d(c[3])).bitPattern, d(c[4]).bitPattern)
            XCTAssertEqual(FdLibm.pow(d(c[5]), 0.190294957).bitPattern, d(c[6]).bitPattern)
            XCTAssertEqual(FdLibm.sin(d(c[7])).bitPattern, d(c[8]).bitPattern)
            XCTAssertEqual(FdLibm.cos(d(c[7])).bitPattern, d(c[9]).bitPattern)
            XCTAssertEqual(FdLibm.atan2(d(c[7]), d(c[5])).bitPattern, d(c[10]).bitPattern)
        }
        XCTAssertEqual(cases.count, 400)
    }

    /// Everything (JSON) holds no withheld reading, profile id or key, in text or hex; the made files (route, GPX,
    /// analysis, combined) hold no withheld reading or key. As Android: the analysis and combined files carry the
    /// analysis's scooterId (the profile id), and the sensor CSV and the raw phone files are the recordings as they are.
    func testNothingSecretInAnyFile() throws {
        let serial = "NSERIAL0099ZZTOP7", profile = "PROFILE-SECRET-77AB", key = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
        var searched = 0
        for ride in try json()["rides"] as! [[String: Any]] {
            for (format, e) in ride["files"] as! [String: [String: Any]] {
                guard let text = (e["text"] as? String) ?? (e["copyOf"] as? String).flatMap({ ride[$0] as? String }) else { continue }
                // The sensor CSV and the raw phone files are the recordings as they are; the rider's own files.
                if format == "sensor_csv" || format == "phone_raw" || format == "motion_raw" { continue }
                let secrets = format == "everything_json" ? [serial, profile, key] : [serial, key]
                for secret in secrets {
                    let hex = secret.utf8.map { String(format: "%02x", $0) }.joined()
                    XCTAssertFalse(text.lowercased().contains(secret.lowercased()), "\(ride["name"]!) \(format) holds \(secret)")
                    XCTAssertFalse(text.lowercased().contains(hex), "\(ride["name"]!) \(format) holds \(secret) in hex")
                }
                searched += 1
            }
        }
        XCTAssertGreaterThan(searched, 100)
    }
}
